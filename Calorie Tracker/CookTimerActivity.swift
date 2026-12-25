#if os(iOS)
import ActivityKit
import AppIntents
import Foundation

/// Running cook timers on the Lock Screen and in the Dynamic Island. Shared by the app and its widgets.
nonisolated struct CookTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        struct Row: Codable, Hashable, Identifiable {
            let id: UUID
            let step: String
            let start: Date
            let end: Date
        }

        var title: String
        /// The ones ending first, as many as fit.
        var rows: [Row]
        /// How many more there are.
        var others: Int
        /// When the content goes stale: the first end still to come.
        var nextEnd: Date?

        /// The card for when a timer ends is drawn ahead of time, so the clock alone can't tell.
        func isDone(_ row: Row, isStale: Bool) -> Bool {
            row.end <= Date() || (isStale && row.end <= nextEnd ?? .distantPast)
        }
    }
}

/// What the buttons do. Set by the app, which is where they run.
@MainActor
enum CookTimerActions {
    static var addMinute: ((UUID) async -> Void)?
    static var stop: ((UUID) async -> Void)?
}

struct AddCookTimerMinuteIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add a Minute to a Cook Timer"
    static let isDiscoverable = false

    @Parameter(title: "Timer") var timer: String

    init() {}
    init(_ timer: UUID) { self.timer = timer.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: timer) { await CookTimerActions.addMinute?(id) }
        return .result()
    }
}

struct StopCookTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop a Cook Timer"
    static let isDiscoverable = false

    @Parameter(title: "Timer") var timer: String

    init() {}
    init(_ timer: UUID) { self.timer = timer.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: timer) { await CookTimerActions.stop?(id) }
        return .result()
    }
}
#endif
