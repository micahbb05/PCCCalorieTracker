import Foundation

/// Items handed to the app from outside (the share extension) to run through Smart Log.
///
/// On-disk layout, inside the shared app group container:
///   SmartLogImports/<id>/manifest.json
///   SmartLogImports/<id>/image-0.jpg …
///
/// The share extension keeps its own copy of the manifest type and writer
/// (`Calorie Tracker Share/SmartLogShareInboxWriter.swift`); keep the two in sync.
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
    /// Imports older than this are dropped instead of opening a stale Smart Log run.
    static let maxAge: TimeInterval = 6 * 60 * 60

    static var directoryURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    /// Loads an import and removes it from disk so it is only ever processed once.
    static func take(id: String) -> SmartLogImportItem? {
        guard let directoryURL, isSafeIdentifier(id) else { return nil }
        let itemURL = directoryURL.appendingPathComponent(id, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: itemURL) }
        return load(itemURL: itemURL)
    }

    /// Takes the newest pending import, discarding any older or stale ones.
    static func takeNewestPending() -> SmartLogImportItem? {
        guard let directoryURL,
              let itemURLs = try? FileManager.default.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
              ),
              !itemURLs.isEmpty else {
            return nil
        }

        let items = itemURLs.compactMap { url -> (URL, SmartLogImportItem)? in
            guard let item = load(itemURL: url) else { return nil }
            return (url, item)
        }
        for url in itemURLs {
            try? FileManager.default.removeItem(at: url)
        }
        return items
            .map(\.1)
            .filter { Date().timeIntervalSince($0.createdAt) <= maxAge }
            .max { $0.createdAt < $1.createdAt }
    }

    private static func load(itemURL: URL) -> SmartLogImportItem? {
        let manifestURL = itemURL.appendingPathComponent("manifest.json")
        guard let manifestData = try? Data(contentsOf: manifestURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SmartLogImportManifest.self, from: manifestData) else { return nil }

        let images = manifest.imageFileNames
            .filter(isSafeIdentifier)
            .prefix(AIFoodPhotoService.maxImagesPerRequest)
            .compactMap { try? Data(contentsOf: itemURL.appendingPathComponent($0)) }
        let text = manifest.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedText = (text?.isEmpty ?? true) ? nil : text

        guard !images.isEmpty || cleanedText != nil else { return nil }
        return SmartLogImportItem(id: manifest.id, createdAt: manifest.createdAt, text: cleanedText, images: images)
    }

    /// Ids and file names come from a URL / manifest; refuse anything that could escape the inbox folder.
    private static func isSafeIdentifier(_ value: String) -> Bool {
        !value.isEmpty
            && !value.contains("/")
            && !value.contains("..")
            && value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) }
    }
}
