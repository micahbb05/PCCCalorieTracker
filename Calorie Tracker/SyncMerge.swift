import Foundation

/// When an item was last changed or deleted, so two devices can tell whose copy is right.
/// Items with no mark have only ever been added.
struct SyncMark: Codable, Equatable, Sendable {
    var at: Double
    var deleted: Bool
}

/// Combines two devices' lists item by item, instead of keeping one whole list and losing the other.
enum SyncMerge {
    typealias Marks = [String: SyncMark]

    /// A device that has been away longer than this may bring a deleted item back.
    static let markLifetime: Double = 180 * 86_400

    static func marks(from data: String?) -> Marks {
        guard let data, !data.isEmpty else { return [:] }
        return (try? JSONDecoder().decode(Marks.self, from: Data(data.utf8))) ?? [:]
    }

    /// Adds what changed between two versions of a list on this device.
    static func marks<Item: Identifiable>(
        _ marks: Marks,
        recording old: [Item],
        to new: [Item],
        at now: Double,
        isMoved: (UUID) -> Bool = { _ in false },
        isSame: (Item, Item) -> Bool
    ) -> Marks where Item.ID == UUID {
        var marks = marks
        func mark(_ id: UUID, deleted: Bool) {
            // Always later than the change before it, even if the clock was set back.
            let earlier = marks[id.uuidString]?.at ?? 0
            marks[id.uuidString] = SyncMark(at: max(now, earlier + 0.001), deleted: deleted)
        }

        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Set(new.map(\.id))
        for item in new {
            if let previous = before[item.id] {
                if !isSame(previous, item) { mark(item.id, deleted: false) }
            } else if marks[item.id.uuidString]?.deleted == true {
                // Put back with Undo.
                mark(item.id, deleted: false)
            }
        }
        for id in before.keys where !kept.contains(id) && !isMoved(id) { mark(id, deleted: true) }
        return marks
    }

    static func merged(_ first: Marks, _ second: Marks, now: Double = Date().timeIntervalSince1970) -> Marks {
        first.merging(second) { a, b in
            if a.at == b.at { return a.deleted ? a : b }
            return a.at > b.at ? a : b
        }
        .filter { $0.value.at > now - markLifetime }
    }

    /// Everything either device has, except what was deleted. When both have an item, the copy changed last
    /// wins; `preferred` settles the rest and gives the order.
    static func items<Item: Identifiable>(
        preferred: [Item],
        other: [Item],
        preferredMarks: Marks,
        otherMarks: Marks,
        combine: (_ winner: Item, _ loser: Item) -> Item = { winner, _ in winner }
    ) -> [Item] where Item.ID == UUID {
        func isDeleted(_ id: UUID) -> Bool {
            let key = id.uuidString
            guard let mark = [preferredMarks[key], otherMarks[key]].compactMap({ $0 }).max(by: {
                ($0.at, $0.deleted ? 1 : 0) < ($1.at, $1.deleted ? 1 : 0)
            }) else { return false }
            return mark.deleted
        }

        let others = Dictionary(other.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<UUID> = []
        var result: [Item] = []
        for item in preferred where !isDeleted(item.id) && seen.insert(item.id).inserted {
            guard let copy = others[item.id] else {
                result.append(item)
                continue
            }
            let key = item.id.uuidString
            let otherIsNewer = (otherMarks[key]?.at ?? 0) > (preferredMarks[key]?.at ?? 0)
            result.append(otherIsNewer ? combine(copy, item) : combine(item, copy))
        }

        // Items only the other list has go after the item they followed there, so new ones stay at the top.
        var previous: UUID?
        for item in other where !isDeleted(item.id) {
            if seen.insert(item.id).inserted {
                let index = previous.flatMap { id in result.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
                result.insert(item, at: index)
            }
            previous = item.id
        }
        return result
    }
}

/// The lists as last loaded or recorded, so data arriving from iCloud isn't mistaken for a change made here.
final class SyncBaseline {
    var entries: [MealEntry] = []
    var exercises: [ExerciseEntry] = []
    var savedFoods: [QuickAddFood] = []
    var recipes: [Recipe] = []
}
