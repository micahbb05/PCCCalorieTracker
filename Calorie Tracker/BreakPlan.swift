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

    // MARK: Eating over

    /// Calories over what is burned that each day of a break allows for. The whole break shares them.
    static let allowancePerDay = 200

    var days: [String] {
        var days: [String] = [], day: String? = firstDay
        while let current = day, current <= lastDay {
            days.append(current)
            day = CalorieModelEngine.dayIdentifier(after: current)
        }
        return days
    }

    var allowance: Int { days.count * Self.allowancePerDay }

    /// How far over (or under) a day ended up. Nothing logged doesn't mean nothing was eaten.
    static func difference(consumed: Int, goal: Int) -> Int { consumed > 0 ? consumed - goal : 0 }

    /// Calories over for the break's days before `end`, less those under. Days without a saved goal are skipped.
    func over(before end: String, consumed: (String) -> Int, goal: (String) -> Int?) -> Int {
        days.filter { $0 < end }.reduce(0) { total, day in
            total + (goal(day).map { Self.difference(consumed: consumed(day), goal: $0) } ?? 0)
        }
    }
}

/// What a finished break added to the calorie balance, so it is only added once and can follow later fixes.
struct BreakExtra: Codable, Equatable {
    let firstDay: String
    var added = 0
    /// The part that didn't fit under the balance limit.
    var dropped = 0
}

extension CalorieBalanceState {
    /// Adds what a finished break went over its allowance by. A break still going adds nothing.
    /// `over` covers all of its days. Once a day after the break has been counted, it is left alone.
    mutating func settleBreak(_ plan: BreakPlan, over: Int, today: String) {
        guard let lastObservedDayIdentifier, lastObservedDayIdentifier <= plan.lastDay else { return }
        var extra = breakExtra.flatMap { $0.firstDay == plan.firstDay ? $0 : nil } ?? BreakExtra(firstDay: plan.firstDay)
        let target = plan.lastDay < today ? max(over - plan.allowance, 0) : 0
        let change = target - extra.added - extra.dropped
        guard change != 0 else { return }
        if change > 0 {
            let capped = Self.cappedBalance(remainingBalanceCalories + change)
            extra.added += change - capped.dropped
            extra.dropped += capped.dropped
            droppedBalanceCalories += capped.dropped
            remainingBalanceCalories = capped.balance
        } else {
            let undropped = min(-change, extra.dropped)
            extra.dropped -= undropped
            droppedBalanceCalories -= min(undropped, max(droppedBalanceCalories, 0))
            let removed = -change - undropped
            extra.added -= removed
            // Some of it may have been let go already.
            remainingBalanceCalories = max(remainingBalanceCalories - removed, min(remainingBalanceCalories, 0))
        }
        breakExtra = extra
    }
}
