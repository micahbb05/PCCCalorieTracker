import Foundation

/// Days spent eating what you burn before going back to the usual goal.
/// The goal itself is never changed, so it returns as it was the day after.
struct BreakPlan: Codable, Equatable {
    nonisolated static let key = "breakPlanData"

    let firstDay: String
    let lastDay: String

    /// Stays true for the days already spent on a break after it ends, so they are never counted like other days.
    func contains(_ identifier: String) -> Bool { firstDay <= identifier && identifier <= lastDay }

    init(firstDay: String, lastDay: String) {
        self.firstDay = firstDay
        self.lastDay = lastDay
    }

    init?(data: String?) {
        guard let data, !data.isEmpty,
              let plan = try? JSONDecoder().decode(Self.self, from: Data(data.utf8)) else { return nil }
        self = plan
    }

    /// A break through `lastDay`. It carries on from one still going, or that ended yesterday.
    init(until lastDay: String, from today: String, changing old: BreakPlan? = nil) {
        var first = today
        if let old, old.firstDay <= today, let next = CalorieModelEngine.dayIdentifier(after: old.lastDay), next >= today {
            first = old.firstDay
        }
        self.init(firstDay: first, lastDay: max(lastDay, today))
    }

    /// The break without today or anything after it. Nil when it only started today.
    func ended(on today: String) -> BreakPlan? {
        guard let yesterday = CalorieModelEngine.dayIdentifier(before: today), yesterday >= firstDay else { return nil }
        return BreakPlan(firstDay: firstDay, lastDay: min(lastDay, yesterday))
    }
}
