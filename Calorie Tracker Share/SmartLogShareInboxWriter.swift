import Foundation

/// Mirror of `SmartLogImportManifest` in the main app (`Calorie Tracker/SmartLogImportInbox.swift`).
/// Keep the two in sync.
struct SmartLogImportManifest: Codable {
    static let currentVersion = 1

    var version: Int
    var id: String
    var createdAt: Date
    var text: String?
    var imageFileNames: [String]
}

enum SmartLogShareInboxWriter {
    static let appGroupIdentifier = "group.Micah.Calorie-Tracker"
    static let directoryName = "SmartLogImports"

    /// Writes the shared content into the app-group inbox and returns its id.
    static func write(images: [Data], text: String?) -> String? {
        guard let root = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent(directoryName, isDirectory: true) else {
            return nil
        }

        let id = UUID().uuidString
        let itemURL = root.appendingPathComponent(id, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: itemURL, withIntermediateDirectories: true)
            var fileNames: [String] = []
            for (index, data) in images.enumerated() {
                let name = "image-\(index).jpg"
                try data.write(to: itemURL.appendingPathComponent(name), options: .atomic)
                fileNames.append(name)
            }
            let manifest = SmartLogImportManifest(
                version: SmartLogImportManifest.currentVersion,
                id: id,
                createdAt: Date(),
                text: text,
                imageFileNames: fileNames
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            // Manifest last, so the app never sees a half-written item.
            try encoder.encode(manifest).write(to: itemURL.appendingPathComponent("manifest.json"), options: .atomic)
            return id
        } catch {
            try? FileManager.default.removeItem(at: itemURL)
            return nil
        }
    }
}
