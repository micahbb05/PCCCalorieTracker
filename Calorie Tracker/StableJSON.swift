import Foundation

/// JSON for saved state. Keys are sorted so equal values always give equal text: sync and saving compare
/// that text to tell whether anything changed, and the default encoder orders keys differently every time.
nonisolated enum StableJSON {
    static func string<T: Encodable>(_ value: T) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }
}
