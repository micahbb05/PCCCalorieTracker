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

        @discardableResult
        func run(now: Date = .now) async throws -> Bool {
            if let pending { return try await pending.value != nil }
            let job = Task.detached(priority: .utility) {
                let version = await CommonFoods.shared.value?.version ?? 0
                return try await CommonFoodsUpdate.check(against: version)
            }
            pending = job
            defer { pending = nil }
            let newer = try await job.value
            if let newer {
                CommonFoods.use(newer)
                installedVersion = newer.version
            }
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

    /// Downloads and saves the server's list when it's newer. Nil when it isn't.
    static func check(
        against version: Int, saveTo file: URL = savedFile,
        fetch: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    ) async throws -> CommonFoods? {
        // Only the version is sent, nothing about the person.
        var request = URLRequest(url: source.appending(queryItems: [.init(name: "version", value: "\(version)"), .init(name: "format", value: "\(format)")]))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.allowsConstrainedNetworkAccess = false
        let (data, response) = try await fetch(request)
        guard let http = response as? HTTPURLResponse else { throw Problem.answer }
        if http.statusCode == 204 { return nil }
        guard http.statusCode == 200 else { throw Problem.answer }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == http.value(forHTTPHeaderField: "X-Food-List-SHA256") else { throw Problem.damaged }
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
