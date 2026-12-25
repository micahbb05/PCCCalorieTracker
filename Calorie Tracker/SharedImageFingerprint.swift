import CoreGraphics
import Foundation
import ImageIO

/// A tiny grayscale rendering of an image, used to recognize the same screenshot after the share
/// extension has resized and re-encoded it. Shares carry no photo library identifier, so the pixels
/// are the only thing linking a shared image to its copy in the library.
nonisolated struct SharedImageFingerprint: Codable, Equatable, Sendable {
    private static let columns = 48
    private static let rows = 96
    /// Brightness difference (0–255) at which a cell counts as changed.
    private static let cellTolerance = 20
    /// Cells that may differ. Resizing and JPEG change none this much, while a screenshot of the same page
    /// with other numbers changes only a few. Too strict offers a picture twice; too loose hides a new one.
    private static let maxChangedCells = 2

    let aspectRatio: Double
    let cells: Data

    init?(imageData: Data) {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 768,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.height > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: Self.columns * Self.rows)
        let didDraw = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: Self.columns,
                height: Self.rows,
                bitsPerComponent: 8,
                bytesPerRow: Self.columns,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: Self.columns, height: Self.rows))
            return true
        }
        guard didDraw else { return nil }
        aspectRatio = Double(image.width) / Double(image.height)
        cells = Data(pixels)
    }

    func matches(_ other: SharedImageFingerprint) -> Bool {
        guard cells.count == other.cells.count, !cells.isEmpty,
              abs(aspectRatio - other.aspectRatio) <= 0.02 * max(aspectRatio, other.aspectRatio) else { return false }
        let changed = zip(cells, other.cells).reduce(into: 0) { count, pair in
            if abs(Int(pair.0) - Int(pair.1)) > Self.cellTolerance { count += 1 }
        }
        return changed <= Self.maxChangedCells
    }
}

/// Remembers images that recently arrived through the share sheet, so screenshot detection
/// does not offer the same picture a second time.
enum RecentlySharedImages {
    private struct Entry: Codable {
        let sharedAt: Date
        let fingerprint: SharedImageFingerprint
    }

    private static let defaultsKey = "smartLogRecentlySharedImageFingerprints"
    /// Comfortably longer than the detector's look-back window.
    private static let maxAge: TimeInterval = 60 * 60
    private static let maxEntries = 30

    static func record(_ fingerprints: [SharedImageFingerprint]) {
        guard !fingerprints.isEmpty else { return }
        let entries = currentEntries() + fingerprints.map { Entry(sharedAt: Date(), fingerprint: $0) }
        guard let data = try? JSONEncoder().encode(Array(entries.suffix(maxEntries))) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    static func contains(_ fingerprint: SharedImageFingerprint) -> Bool {
        currentEntries().contains { $0.fingerprint.matches(fingerprint) }
    }

    private static func currentEntries() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries.filter { Date().timeIntervalSince($0.sharedAt) <= maxAge }
    }
}
