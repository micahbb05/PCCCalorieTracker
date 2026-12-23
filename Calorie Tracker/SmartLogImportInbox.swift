import Foundation

/// The queue older versions of the share extension filled. Shares are `AIJob`s now; the app only empties
/// what is left here after an update.
///
/// On-disk layout, inside the shared app group container:
///   SmartLogImports/<id>/manifest.json
///   SmartLogImports/<id>/image-0.jpg …
struct SmartLogImportManifest: Codable, Equatable {
    static let currentVersion = 1

    var version: Int
    var id: String
    var createdAt: Date
    var text: String?
    var imageFileNames: [String]
}

struct SmartLogImportItem: Equatable {
    let id: String
    let createdAt: Date
    let text: String?
    let images: [Data]
}

enum SmartLogImportInbox {
    static let appGroupIdentifier = "group.Micah.Calorie-Tracker"
    static let directoryName = "SmartLogImports"

    static var directoryURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    /// Every queued import, oldest first. Leaves them on disk; call `remove(ids:)` once they are processed.
    static func pendingItems(in directory: URL? = directoryURL) -> [SmartLogImportItem] {
        guard let directory,
              let itemURLs = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        return itemURLs
            .compactMap(load(itemURL:))
            .sorted { $0.createdAt < $1.createdAt }
    }

    static func remove(ids: [String], in directory: URL? = directoryURL) {
        guard let directory else { return }
        for id in ids where isSafeIdentifier(id) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(id, isDirectory: true))
        }
    }

    private static func load(itemURL: URL) -> SmartLogImportItem? {
        let manifestURL = itemURL.appendingPathComponent("manifest.json")
        guard let manifestData = try? Data(contentsOf: manifestURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SmartLogImportManifest.self, from: manifestData) else { return nil }

        let images = manifest.imageFileNames
            .filter(isSafeIdentifier)
            .compactMap { try? Data(contentsOf: itemURL.appendingPathComponent($0)) }
        let text = manifest.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedText = (text?.isEmpty ?? true) ? nil : text

        guard !images.isEmpty || cleanedText != nil else { return nil }
        // The folder name is what `remove(ids:)` deletes, so use it as the id.
        return SmartLogImportItem(id: itemURL.lastPathComponent, createdAt: manifest.createdAt, text: cleanedText, images: images)
    }

    /// File names come from a manifest; refuse anything that could escape the inbox folder.
    private static func isSafeIdentifier(_ value: String) -> Bool {
        !value.isEmpty
            && !value.contains("/")
            && !value.contains("..")
            && value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) }
    }
}
