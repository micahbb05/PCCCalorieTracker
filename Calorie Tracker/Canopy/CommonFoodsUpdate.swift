import CryptoKit
import Foundation
import Observation

/// Keeps the food list on this iPhone up to date with the server's. Searching never waits for it.
nonisolated enum CommonFoodsUpdate {
    enum Problem: Error { case answer, damaged }

    static let source = URL(string: "https://us-central1-calorie-tracker-364e3.cloudfunctions.net/foodList")!
    /// The columns this version of the app reads.
    static let format = 2
    private static let checkedKey = "commonFoodsCheckedAt"
    @MainActor static let refresh = Refresh()

    /// Keep concurrent foreground checks from downloading the list twice.
    @MainActor @Observable
    final class Refresh {
        private var pending: Task<CommonFoods?, Error>?
        private(set) var installedVersion = 0

        /// `expected` is the version a push named.
        @discardableResult
        func run(now: Date = .now, expecting expected: Int = 0) async throws -> Bool {
            if let running = pending {
                let newer = try? await running.value
                if expected == 0 { return try await running.value != nil }
                // It may have asked just before that version was out.
                if let newer, newer.version >= expected { return true }
                if pending == running { pending = nil }
            }
            let job = Task.detached(priority: .utility) { () -> CommonFoods? in
                let version = await CommonFoods.shared.value?.version ?? 0
                if expected > 0, version >= expected { return nil }
                let newer = try await CommonFoodsUpdate.check(against: version, expecting: expected, base: CommonFoods.file(version: version))
                if let newer { CommonFoods.use(newer) }
                return newer
            }
            pending = job
            defer { if pending == job { pending = nil } }
            let newer = try await job.value
            if let newer { installedVersion = newer.version }
            UserDefaults.standard.set(now, forKey: CommonFoodsUpdate.checkedKey)
            return newer != nil
        }
    }

    /// The last list the server sent.
    static var savedFile: URL {
        URL.applicationSupportDirectory.appending(path: "CommonFoods.tsv")
    }

    /// Once a day at most, or at the next chance after a failed try.
    static func checkIfDue(now: Date = .now) {
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: checkedKey) as? Date ?? .distantPast
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              abs(now.timeIntervalSince(last)) > 24 * 60 * 60 else { return }
        Task { _ = try? await refresh.run(now: now) }
    }

    /// The version a push from the server names, or nil for any other push.
    static func pushedVersion(in userInfo: [AnyHashable: Any]) -> Int? {
        (userInfo["foodList"] as? String).flatMap(Int.init)
    }

    /// Downloads and saves the server's list when it's newer. Nil when it isn't. With `base`, the list this
    /// device has, only what changed is downloaded when the server still knows that version.
    static func check(
        against version: Int, expecting expected: Int = 0, base: Data? = nil, saveTo file: URL = savedFile,
        fetch: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    ) async throws -> CommonFoods? {
        // Only the version is sent, nothing about the person.
        var query = [URLQueryItem(name: "version", value: "\(version)"), URLQueryItem(name: "format", value: "\(format)")]
        if base != nil { query.append(.init(name: "changes", value: "1")) }
        if expected > 0 { query.append(.init(name: "expected", value: "\(expected)")) }
        var request = URLRequest(url: source.appending(queryItems: query))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.allowsConstrainedNetworkAccess = false
        let (answer, response) = try await fetch(request)
        guard let http = response as? HTTPURLResponse else { throw Problem.answer }
        if http.statusCode == 204 {
            // Counts as a failed try, so it's checked again soon.
            if expected > version { throw Problem.answer }
            return nil
        }
        guard http.statusCode == 200 else { throw Problem.answer }
        func isWhole(_ data: Data) -> Bool {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == http.value(forHTTPHeaderField: "X-Food-List-SHA256")
        }
        var data = answer
        if let base, http.value(forHTTPHeaderField: "X-Food-List-Changes-From") == "\(version)" {
            guard let changed = FoodListChanges.apply(answer, to: base), isWhole(changed) else {
                // The list here isn't quite the one the server compared with, so the whole one is needed.
                return try await check(against: version, expecting: expected, saveTo: file, fetch: fetch)
            }
            data = changed
        }
        guard isWhole(data) else { throw Problem.damaged }
        guard let foods = CommonFoods.checked(data), foods.version > version else { throw Problem.damaged }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        // It can always be downloaded again.
        var file = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
        return foods
    }
}

/// What changed between two lists, as `foodListChanges` on the server writes it: `=120 45` keeps 45 lines of
/// the old list from line 120 on, and `+` starts a new line.
nonisolated enum FoodListChanges {
    /// Nil when the changes don't fit this list. Works on bytes, so every line stays exactly as it was.
    static func apply(_ changes: Data, to old: Data) -> Data? {
        let newline = UInt8(ascii: "\n")
        let lines = old.split(separator: newline, omittingEmptySubsequences: false)
        var result = Data(capacity: old.count + changes.count), isFirst = true
        func add(_ line: Data) {
            if !isFirst { result.append(newline) }
            isFirst = false
            result.append(line)
        }
        for change in changes.split(separator: newline, omittingEmptySubsequences: false) {
            switch change.first {
            case UInt8(ascii: "+"):
                add(change.dropFirst())
            case UInt8(ascii: "="):
                let numbers = String(decoding: change.dropFirst(), as: UTF8.self).split(separator: " ").compactMap { Int($0) }
                guard numbers.count == 2, numbers[0] >= 0, numbers[1] > 0,
                      numbers[0] < lines.count, numbers[1] <= lines.count - numbers[0] else { return nil }
                for line in lines[numbers[0]..<(numbers[0] + numbers[1])] { add(line) }
            default:
                return nil
            }
        }
        return result
    }
}
