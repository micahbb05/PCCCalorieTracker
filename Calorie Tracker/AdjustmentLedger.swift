import Foundation

/// The two ways to correct calories burned. Learned is the one people use. Weekly was used before version 2.0, and
/// is still worked out so an export can compare them.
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

/// What each method gave each day.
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

    struct CarriedOver: Codable, Equatable {
        /// The first day it was used.
        let day: String
        let base: Int
    }

    /// Weekly until `moveToLearned`.
    var mode = AdjustmentMode.weekly
    var days: [String: Day] = [:]
    var switches: [Switch] = []
    var estimate: LearnedBurnEngine.Estimate?
    /// The calorie balance as it would be under the method that isn't in use.
    var otherBalance: CalorieBalanceState?
    /// What Weekly had reached, which Learned goes on from. Nil when it started from its own estimate.
    var carriedOver: CarriedOver?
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
        estimate.map { BurnAdjustment(base: $0.base, activityShare: LearnedBurnEngine.activityShare) }
    }

    /// What each method adds to resting and activity. With smart adjustment off, both are the starting estimate.
    func adjustments(resting: Int, isLearning: Bool, weeklyOffset: Int) -> [AdjustmentMode: BurnAdjustment] {
        let starting = LearnedBurnEngine.startingAdjustment(resting: resting)
        guard isLearning else { return [.weekly: mode == .weekly ? .none : starting, .learned: starting] }
        return [.weekly: BurnAdjustment(base: weeklyOffset), .learned: learnedAdjustment ?? starting]
    }

    // MARK: - Moving to Learned

    /// Weekly adjustments before its number is worth keeping.
    static let settledWeeks = 4
    /// Closer than this isn't worth changing someone's goal for.
    private static let smallDifference = 200

    /// Puts Learned in use from `today` on. Someone who has used Weekly for a while keeps the number it reached, unless
    /// their food and weight say it's far off. Everyone else starts from Learned's own estimate.
    /// False while a number that may be kept can't be checked yet.
    mutating func moveToLearned(on today: String, isLearning: Bool, weeklyOffset: Int, weeks: Int) -> Bool {
        guard mode == .weekly else { return false }
        if isLearning, weeks >= Self.settledWeeks {
            guard hasHistory, let estimate else { return false }
            let recent = days.filter { $0.key < today }.sorted { $0.key < $1.key }.suffix(28).map(\.value.activity)
            let activity = recent.isEmpty ? 0 : Double(recent.reduce(0, +)) / Double(recent.count)
            // The part of activity Learned doesn't count is in Weekly's number.
            let base = weeklyOffset + Int((activity * (1 - LearnedBurnEngine.activityShare)).rounded())
            if abs(base - estimate.base) <= max(estimate.margin, Self.smallDifference) {
                carriedOver = CarriedOver(day: today, base: base)
                self.estimate = estimate.moved(to: base)
            }
        }
        mode = .learned
        // Finished days keep the totals they were saved with.
        for (identifier, day) in days where identifier < today && day.weekly != nil {
            days[identifier]?.learned = day.weekly
        }
        return true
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
}
