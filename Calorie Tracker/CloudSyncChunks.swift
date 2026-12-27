// Calorie Tracker 2026
import Foundation
import CryptoKit

/// The head is small and always fetched. A matching digest lets a device reuse an
/// already downloaded section; changed sections and the head commit atomically.
nonisolated struct CloudSyncChunkManifest: Codable, Equatable, Sendable {
    static let format = 1
    let version: Int
    let digests: [String: String]

    init(chunks: [String: Data]) {
        version = Self.format
        digests = chunks.mapValues(Self.digest)
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func changedKeys(comparedTo previous: CloudSyncChunkManifest?) -> Set<String> {
        Set(digests.keys.filter { digests[$0] != previous?.digests[$0] })
    }

    func removedKeys(comparedTo previous: CloudSyncChunkManifest?) -> Set<String> {
        Set(previous?.digests.keys.map { $0 } ?? []).subtracting(digests.keys)
    }

    func validates(_ chunks: [String: Data]) -> Bool {
        version == Self.format && chunks.mapValues(Self.digest) == digests
    }
}

/// Split the encoded envelope, without changing the existing payload/merge model.
/// Historical dictionaries use bounded buckets containing exact raw JSON members.
/// Unrecognized legacy formats remain single fields.
nonisolated enum CloudSyncChunks {
    enum Failure: Error { case malformed, inconsistent, unsupportedVersion }
    private static let archiveFields: Set<String> = [
        "dailyEntryArchiveData", "dailyCalorieGoalArchiveData",
        "dailyBurnedCalorieArchiveData", "dailyGoalTypeArchiveData",
        "dailyExerciseArchiveData"
    ]
    private static let bucketCount = 16

    static func split<T: Encodable>(_ envelope: T) throws -> [String: Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard var root = try JSONSerialization.jsonObject(with: encoder.encode(envelope)) as? [String: Any],
              let payload = root.removeValue(forKey: "payload") as? [String: Any] else {
            throw Failure.malformed
        }
        var chunks = ["meta": try encode(root)]
        for (key, value) in payload {
            if archiveFields.contains(key), let string = value as? String,
               let archive = try? splitArchive(string) {
                chunks["archive-\(key)"] = try encode(archive.keys)
                for (bucket, data) in archive.buckets { chunks["bucket-\(key)-\(bucket)"] = data }
            } else {
                chunks["field-\(key)"] = try encode(value)
            }
        }
        return chunks
    }

    static func assemble<T: Decodable>(_ type: T.Type, chunks: [String: Data]) throws -> T {
        guard let meta = chunks["meta"], var root = try decode(meta) as? [String: Any] else {
            throw Failure.malformed
        }
        var payload: [String: Any] = [:]
        for (key, data) in chunks {
            if key.hasPrefix("field-") {
                payload[String(key.dropFirst(6))] = try decode(data)
            } else if key.hasPrefix("archive-") {
                let field = String(key.dropFirst(8))
                guard let keys = try decode(data) as? [String], Set(keys).count == keys.count else {
                    throw Failure.malformed
                }
                var buckets: [String: [String: String]] = [:]
                var members: [String] = []
                for day in keys {
                    let bucket = bucketFor(day)
                    if buckets[bucket] == nil {
                        guard let data = chunks["bucket-\(field)-\(bucket)"],
                              let items = try decode(data) as? [String: String] else { throw Failure.inconsistent }
                        buckets[bucket] = items
                    }
                    guard let member = buckets[bucket]?[day] else { throw Failure.inconsistent }
                    members.append(member)
                }
                payload[field] = "{" + members.joined(separator: ",") + "}"
            }
        }
        root["payload"] = payload
        return try JSONDecoder().decode(type, from: encode(root))
    }

    private static func bucketFor(_ key: String) -> String {
        // Swift's hashValue is randomized across processes; SHA-256 is stable.
        String(Array(SHA256.hash(data: Data(key.utf8)))[0] % UInt8(bucketCount))
    }

    /// Keep each day's raw JSON member, not re-encoded NSNumber values. This
    /// preserves date precision, float notation, escaping, and original key order.
    private static func splitArchive(_ text: String) throws -> (keys: [String], buckets: [String: Data])? {
        let bytes = Array(text.utf8)
        guard bytes.first == 123, bytes.last == 125,
              let validObject = try decode(Data(bytes)) as? [String: Any] else { return nil }
        if bytes.count == 2 { return ([], [:]) }
        var keys: [String] = []
        var buckets: [String: [String: String]] = [:]
        var start = 1
        var depth = 0
        var inString = false
        var escaped = false
        func addMember(endingAt end: Int) throws -> Bool {
            // Legacy whitespace before a key stays in its original single field.
            guard start < end, bytes[start] == 34 else { return false }
            var keyEnd = start + 1
            var keyEscaped = false
            while keyEnd < end {
                let b = bytes[keyEnd]
                if keyEscaped { keyEscaped = false }
                else if b == 92 { keyEscaped = true }
                else if b == 34 { break }
                keyEnd += 1
            }
            guard keyEnd + 1 < end, bytes[keyEnd + 1] == 58 else { return false }
            let key = try JSONDecoder().decode(String.self, from: Data(bytes[start...keyEnd]))
            let member = String(decoding: bytes[start..<end], as: UTF8.self)
            let bucket = bucketFor(key)
            guard buckets[bucket, default: [:]].updateValue(member, forKey: key) == nil else { return false }
            keys.append(key)
            return true
        }
        for i in 1..<(bytes.count - 1) {
            let b = bytes[i]
            if inString {
                if escaped { escaped = false }
                else if b == 92 { escaped = true }
                else if b == 34 { inString = false }
            } else {
                switch b {
                case 34: inString = true
                case 123, 91: depth += 1
                case 125, 93: depth -= 1
                case 44 where depth == 0:
                    guard try addMember(endingAt: i) else { return nil }
                    start = i + 1
                default: break
                }
            }
        }
        guard try addMember(endingAt: bytes.count - 1),
              keys.count == validObject.count else { return nil }
        return (keys, try buckets.mapValues(encode))
    }

    private static func encode(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
    }

    private static func decode(_ data: Data) throws -> Any {
        try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }
}
