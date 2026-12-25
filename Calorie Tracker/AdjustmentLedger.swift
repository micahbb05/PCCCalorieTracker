import Foundation

/// The two ways to correct calories burned. Both are worked out every day, whichever one is in use.
enum AdjustmentMode: String, Codable, CaseIterable {
    /// Compares two weeks of weigh-ins and moves the adjustment a little each week.
    case weekly
    /// `LearnedBurnEngine`: corrected formulas, and an estimate that updates daily from all history.
    case learned

    var other: AdjustmentMode { self == .weekly ? .learned : .weekly }
}

/// Turns burn from the formulas (resting plus activity) into the burn the app uses.
struct BurnAdjustment: Codable, Equatable {
    static let none = BurnAdjustment(base: 0)

    /// Calories added whatever the activity.
    var base: Int
    var activityShare = 1.0

    func offset(activity: Int) -> Int {
        base - Int((Double(max(activity, 0)) * (1 - activityShare)).rounded())
    }

    func burned(formula: Int, resting: Int) -> Int {
        max(formula + offset(activity: formula - resting), 1)
    }

    /// The reverse of `burned(formula:resting:)`.
    func formula(burned: Int, resting: Int) -> Int {
        guard activityShare < 1 else { return max(burned - base, 1) }
        return resting + max(Int((Double(burned - base - resting) / activityShare).rounded()), 0)
    }
}

/// What each method gave each day, so switching can put the other one's days, goals, and calorie balance in place
/// as if it had been in use all along.
struct AdjustmentLedger: Codable, Equatable {
    struct Totals: Codable, Equatable {
        var adjustment: BurnAdjustment
        var burned: Int
        var goal: Int
    }

    struct Day: Codable, Equatable {
        var resting: Int
        var activity: Int
        /// Missing for days before both methods were tracked.
        var weekly: Totals?
        var learned: Totals?

        var formula: Int { resting + activity }

        subscript(mode: AdjustmentMode) -> Totals? {
            get { mode == .weekly ? weekly : learned }
            set { if mode == .weekly { weekly = newValue } else { learned = newValue } }
        }
    }

    struct Switch: Codable, Equatable {
        let at: Date
        let to: AdjustmentMode
    }

    static let key = "adjustmentLedgerData"
    /// The copy from iCloud. Kept apart because only the device that reads Health uses one.
    static let syncedKey = "syncedAdjustmentLedgerData"

    var mode = AdjustmentMode.weekly
    var days: [String: Day] = [:]
    var switches: [Switch] = []
    var estimate: LearnedBurnEngine.Estimate?
    /// The calorie balance as it would be under the method that isn't in use.
    var otherBalance: CalorieBalanceState?
    /// Average burn and the matching base, when the user has set it.
    var setBurn: Int?
    var setBase: Int?
    var wrongFoodDays: [String] = []
    var weightShiftDays: [String] = []
    /// Activity from before tracking started has been read from Health.
    var hasHistory = false

    static func load(defaults: UserDefaults = .standard) -> AdjustmentLedger {
        defaults.string(forKey: key).flatMap {
            try? JSONDecoder().decode(Self.self, from: Data($0.utf8))
        } ?? AdjustmentLedger()
    }

    /// `current`, unless the other copy covers more days, as after reinstalling. Then that one is kept, with any
    /// days only `current` has.
    static func combinedData(_ current: String?, _ other: String?) -> String? {
        func decode(_ raw: String?) -> AdjustmentLedger? {
            raw.flatMap { try? JSONDecoder().decode(Self.self, from: Data($0.utf8)) }
        }
        guard var restored = decode(other) else { return current }
        if let mine = decode(current) {
            guard restored.days.count > mine.days.count else { return current }
            restored.days.merge(mine.days) { saved, _ in saved }
        }
        return StableJSON.string(restored) ?? current
    }

    var learnedAdjustment: BurnAdjustment? {
        guard let base = setBase ?? estimate?.base else { return nil }
        return BurnAdjustment(base: base, activityShare: LearnedBurnEngine.activityShare)
    }

    /// Days with totals for both methods, oldest first.
    var trackedDays: [String] {
        days.filter { $0.value.weekly != nil && $0.value.learned != nil }.keys.sorted()
    }

    func balance(for mode: AdjustmentMode, inUse: CalorieBalanceState) -> CalorieBalanceState {
        guard mode != self.mode, var other = otherBalance else { return inUse }
        other.isEnabled = inUse.isEnabled
        other.countsOverGoal = inUse.countsOverGoal
        return other
    }

    /// Matches a day to the totals saved for the method in use, which can be newer (from background refresh or
    /// Health's final count), and carries the difference over to the other method.
    mutating func reconcile(
        _ identifier: String,
        burned: Int,
        goal: Int,
        goalFollowsBurned: Bool,
        resting: Int,
        adjustments: [AdjustmentMode: BurnAdjustment],
        exactFormula: Int? = nil
    ) {
        var day = days[identifier] ?? Day(resting: resting, activity: 0)
        guard let inUse = day[mode]?.adjustment ?? adjustments[mode],
              let otherAdjustment = day[mode.other]?.adjustment ?? adjustments[mode.other] else { return }
        if day[mode]?.burned != burned || day[mode.other] == nil {
            // Working back from burned can be a calorie off, so Health's own count is used when it's the source.
            let formula = exactFormula.flatMap {
                inUse.burned(formula: $0, resting: day.resting) == burned ? $0 : nil
            } ?? inUse.formula(burned: burned, resting: day.resting)
            day.activity = max(formula - day.resting, 0)
            let otherBurned = otherAdjustment.burned(formula: formula, resting: day.resting)
            let before = day[mode.other] ?? Totals(adjustment: otherAdjustment, burned: burned, goal: goal)
            day[mode.other] = Totals(
                adjustment: otherAdjustment,
                burned: otherBurned,
                goal: goalFollowsBurned ? max(before.goal + otherBurned - before.burned, 1) : before.goal
            )
        }
        day[mode] = Totals(adjustment: inUse, burned: burned, goal: goal)
        days[identifier] = day
    }

    /// Puts the other method in use: every tracked day's totals, and the calorie balance they lead to.
    mutating func switchMode(
        burned: inout [String: Int],
        goals: inout [String: Int],
        offsets: inout [String: Int],
        balance: inout CalorieBalanceState,
        correction: inout CompletedDayCorrection?,
        at date: Date = Date()
    ) {
        let next = mode.other
        let nextBalance = self.balance(for: next, inUse: balance)
        otherBalance = balance
        balance = nextBalance
        if let pending = correction, let before = pending.otherBefore, let after = pending.otherAfter {
            correction = CompletedDayCorrection(
                dayIdentifier: pending.dayIdentifier, balanceBefore: before, balanceAfter: after,
                otherBefore: pending.balanceBefore, otherAfter: pending.balanceAfter
            )
        }
        mode = next
        switches.append(Switch(at: date, to: next))
        restore(burned: &burned, goals: &goals, offsets: &offsets)
    }

    /// Writes the totals of the method in use over whatever is saved for the tracked days before `end`.
    func restore(
        burned: inout [String: Int],
        goals: inout [String: Int],
        offsets: inout [String: Int],
        before end: String? = nil
    ) {
        for (identifier, day) in days {
            if let end, identifier >= end { continue }
            guard let totals = day[mode], day[mode.other] != nil else { continue }
            burned[identifier] = totals.burned
            goals[identifier] = totals.goal
            // Burned minus this is always what the formulas gave, which the weekly method learns from.
            offsets[identifier] = totals.burned - day.formula
        }
    }

    struct Comparison: Equatable {
        let days: Int
        /// Average calories a day: what food and the scale say, and what each method said.
        let scale: Int
        let weekly: Int
        let learned: Int
    }

    static let comparisonDays = 28

    /// Scores both methods against the scale. Nil until water weight can't decide the winner by itself.
    func comparison(before today: String, intake: (String) -> Int, pounds: [String: Double]) -> Comparison? {
        let tracked = trackedDays.filter { $0 < today }
        guard let first = tracked.first, let last = tracked.last,
              let start = CalorieModelEngine.date(fromDayIdentifier: first),
              let end = CalorieModelEngine.date(fromDayIdentifier: last) else { return nil }
        let calendar = CalorieModelEngine.calendar
        let span = (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
        let logged = tracked.filter { intake($0) > 0 && !wrongFoodDays.contains($0) }
        guard span >= Self.comparisonDays, Double(logged.count) >= Double(span) * 0.85,
              !weightShiftDays.contains(where: { $0 >= first }) else { return nil }

        func weight(around date: Date) -> Double? {
            let near = (-3...3).compactMap { calendar.date(byAdding: .day, value: $0, to: date) }
                .compactMap { pounds[CalorieModelEngine.dayIdentifier(for: $0)] }
            return near.count >= 3 ? near.reduce(0, +) / Double(near.count) : nil
        }
        // The last weigh-ins are centered three days before the end, so both sides cover the same days.
        guard let lastMiddle = calendar.date(byAdding: .day, value: -3, to: end),
              let firstMiddle = calendar.date(byAdding: .day, value: 3, to: start),
              let before = weight(around: firstMiddle), let after = weight(around: lastMiddle) else { return nil }
        let change = (after - before) * LearnedBurnEngine.caloriesPerPound / Double(span - 7)
        func average(_ value: (String) -> Int) -> Double {
            Double(logged.reduce(0) { $0 + value($1) }) / Double(logged.count)
        }
        return Comparison(
            days: span,
            scale: Int((average(intake) - change).rounded()),
            weekly: Int(average { days[$0]?.weekly?.burned ?? 0 }.rounded()),
            learned: Int(average { days[$0]?.learned?.burned ?? 0 }.rounded())
        )
    }
}
