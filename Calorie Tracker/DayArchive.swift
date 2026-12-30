import CryptoKit
import Foundation

/// Reads the saved food and exercise history one entry at a time, so an entry that can't be read never takes the
/// rest of the history with it.
nonisolated enum DayArchive {
    static let foodKey = "dailyEntryArchiveData"
    static let exerciseKey = "dailyExerciseArchiveData"

    struct Reading<Item> {
        var days: [String: [Item]]
        /// Days with something in them that couldn't be read.
        var damagedDays: Set<String> = []
        var isDamaged: Bool { !damagedDays.isEmpty }
    }

    private struct Lossy<Item: Decodable>: Decodable {
        let value: Item?
        init(from decoder: Decoder) throws { value = try? Item(from: decoder) }
    }

    private struct LossyDay<Item: Decodable>: Decodable {
        let items: [Item]
        let isDamaged: Bool

        init(from decoder: Decoder) throws {
            guard let list = try? [Lossy<Item>](from: decoder) else {
                (items, isDamaged) = ([], true)
                return
            }
            items = list.compactMap(\.value)
            isDamaged = items.count < list.count
        }
    }

    /// Nil when there is nothing saved, or none of it can be read.
    static func read<Item: Decodable>(_ raw: String, as type: Item.Type = Item.self) -> Reading<Item>? {
        guard !raw.isEmpty else { return nil }
        let data = Data(raw.utf8)
        if let days = try? JSONDecoder().decode([String: [Item]].self, from: data) { return Reading(days: days) }
        guard let days = try? JSONDecoder().decode([String: LossyDay<Item>].self, from: data) else { return nil }
        return Reading(
            days: days.mapValues(\.items),
            damagedDays: Set(days.filter { $0.value.isDamaged }.keys)
        )
    }

    /// Two copies of the history on this device. `primary` is newer and wins day by day; where part of it can't
    /// be read, the other copy fills the gap.
    static func merged<Item: Codable & Identifiable>(
        primary: String, secondary: String, key: String, as type: Item.Type
    ) -> String where Item.ID == UUID {
        guard !primary.isEmpty else { return secondary }
        guard let newer = read(primary, as: type) else {
            guard read(secondary, as: type) != nil else { return primary }
            UnreadableData.keep(primary, key: key)
            return secondary
        }
        if newer.isDamaged { UnreadableData.keep(primary, key: key) }
        // Identical healthy copies still need canonical encoding for legacy entries.
        if !newer.isDamaged && primary.utf8.elementsEqual(secondary.utf8) {
            return StableJSON.string(newer.days) ?? primary
        }
        guard let older = read(secondary, as: type) else { return primary }
        if older.isDamaged { UnreadableData.keep(secondary, key: key) }
        var days = older.days.merging(newer.days) { _, newer in newer }
        for day in newer.damagedDays { days[day] = union(newer.days[day] ?? [], older.days[day] ?? []) }
        return StableJSON.string(days) ?? primary
    }

    static func union<Item: Identifiable>(_ items: [Item], _ others: [Item]) -> [Item] where Item.ID == UUID {
        let ids = Set(items.map(\.id))
        return items + others.filter { !ids.contains($0.id) }
    }

    /// What `saved` has that isn't anywhere in `current`.
    static func additions<Item: Identifiable>(
        in saved: [String: [Item]], missingFrom current: [String: [Item]]
    ) -> [String: [Item]] where Item.ID == UUID {
        let known = Set(current.values.joined().map(\.id))
        return saved.mapValues { $0.filter { !known.contains($0.id) } }.filter { !$0.value.isEmpty }
    }
}

/// Keeps the original of anything that couldn't be read, so nothing is lost for good by saving over it.
nonisolated enum UnreadableData {
    static var folder: URL { LogBackup.folder.appendingPathComponent("Unreadable", isDirectory: true) }

    static func keep(_ raw: String, key: String, in folder: URL = folder) {
        guard !raw.isEmpty else { return }
        let data = Data(raw.utf8)
        // Named for its contents, so the same data is only kept once.
        let name = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        let url = folder.appendingPathComponent("\(key)-\(name).json")
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            UserDefaults.standard.set(raw, forKey: "unreadable-\(key)")
        }
    }
}
