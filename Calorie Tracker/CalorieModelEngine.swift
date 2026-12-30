import Foundation

/// The only place calorie burn, daily goals, and day rollovers are calculated.
///
/// The app and `BackgroundWidgetRefreshService` both use it, so the widget can't drift from the
/// app. Today's goal is always derived from calories burned plus current settings; a saved goal is
/// only a record of a finished day.
enum CalorieModelEngine {
    static let defaultWeightPounds = 170
    private static let defaultHeightInches = 68.0
    /// Net walking energy; BMR is counted separately.
    private static let netWalkingCaloriesPerKgPerKm = 0.50
    private static let strideMultiplier = 0.415
    private static let maxDistanceToStepEstimateMultiplier = 1.15

    // MARK: Days

    static func dayIdentifier(for date: Date = Date()) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 1, components.day ?? 1)
    }

    static func date(fromDayIdentifier identifier: String) -> Date? {
        let parts = identifier.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func interval(ofDay identifier: String) -> DateInterval? {
        date(fromDayIdentifier: identifier).flatMap { calendar.dateInterval(of: .day, for: $0) }
    }

    static func dayIdentifier(after identifier: String) -> String? {
        guard let day = date(fromDayIdentifier: identifier),
              let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
        return dayIdentifier(for: next)
    }

    static func dayIdentifier(before identifier: String) -> String? {
        guard let day = date(fromDayIdentifier: identifier),
              let previous = calendar.date(byAdding: .day, value: -1, to: day) else { return nil }
        return dayIdentifier(for: previous)
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    // MARK: Burned

    static func bmr(for profile: BMRProfile?) -> Int? {
        guard let profile, profile.isComplete else { return nil }
        let weightKg = Double(profile.weightPounds) * 0.45359237
        let heightCm = Double((profile.heightFeet * 12) + profile.heightInches) * 2.54
        let sexConstant = profile.sex == .male ? 5.0 : -161.0
        let raw = (10.0 * weightKg) + (6.25 * heightCm) - (5.0 * Double(profile.age)) + sexConstant
        return max(Int(raw.rounded()), 800)
    }

    static func stepCalories(steps: Int, distanceMeters: Double, profile: BMRProfile?) -> Int {
        guard steps > 0 else { return 0 }
        let profileInches = Double((profile?.heightFeet ?? 0) * 12 + (profile?.heightInches ?? 0))
        let heightMeters = (profileInches > 0 ? profileInches : defaultHeightInches) * 0.0254
        let estimatedMeters = Double(steps) * heightMeters * strideMultiplier
        // Health distance can include workout edits that have no matching steps, so keep it near the step estimate.
        let meters = distanceMeters > 0
            ? min(distanceMeters, estimatedMeters * maxDistanceToStepEstimateMultiplier)
            : estimatedMeters
        let profilePounds = profile?.weightPounds ?? 0
        let weightKg = Double(profilePounds > 0 ? profilePounds : defaultWeightPounds) * 0.45359237
        return max(Int((weightKg * meters / 1000 * netWalkingCaloriesPerKgPerKm).rounded()), 0)
    }

    /// Step calories already covered by exercise: a run's steps, or those taken while lifting or on a hike.
    static func reclassifiedWalkingCalories(
        exercises: [ExerciseEntry],
        stepCalories: Int,
        profile: BMRProfile?
    ) -> Int {
        let requested = exercises.reduce(0) { total, entry in
            guard entry.exerciseType == .running else {
                // Never more than the workout itself, or adding one would lower the day's total.
                return total + min(max(entry.reclassifiedWalkingCalories, 0), max(entry.calories, 0))
            }
            let inferred = ExerciseCalorieService.walkingEquivalentCalories(
                type: .running,
                durationMinutes: entry.durationMinutes,
                distanceMiles: entry.distanceMiles,
                weightPounds: profile?.weightPounds ?? defaultWeightPounds
            )
            return total + max(entry.reclassifiedWalkingCalories, inferred)
        }
        return min(requested, stepCalories)
    }

    static func burned(
        bmr: Int,
        stepCalories: Int,
        exercises: [ExerciseEntry],
        profile: BMRProfile?,
        adjustment: BurnAdjustment
    ) -> Int {
        let reclassified = reclassifiedWalkingCalories(exercises: exercises, stepCalories: stepCalories, profile: profile)
        let exerciseCalories = exercises.reduce(0) { $0 + $1.calories }
        let baseline = max(bmr + max(stepCalories - reclassified, 0) + exerciseCalories, 1)
        return adjustment.burned(formula: baseline, resting: bmr)
    }

    /// A finished day's burn after its logged exercise changed, leaving everything else in it alone.
    /// `activity` is what the day was saved with, which limits how much walking a run can stand in for.
    static func burned(
        changing burned: Int,
        from before: [ExerciseEntry],
        to after: [ExerciseEntry],
        activity: Int?,
        resting: Int,
        profile: BMRProfile?,
        adjustment: BurnAdjustment
    ) -> Int {
        func calories(_ exercises: [ExerciseEntry]) -> Int { exercises.reduce(0) { $0 + $1.calories } }
        func walking(_ exercises: [ExerciseEntry], _ steps: Int) -> Int {
            reclassifiedWalkingCalories(exercises: exercises, stepCalories: steps, profile: profile)
        }
        let steps = activity.map { max($0 - calories(before) + walking(before, .max), 0) } ?? .max
        let change = (calories(after) - walking(after, steps)) - (calories(before) - walking(before, steps))
        guard change != 0 else { return burned }
        let formula = adjustment.formula(burned: burned, resting: resting)
        return adjustment.burned(formula: max(formula + change, 1), resting: resting)
    }

    // MARK: Goal

    /// The user's calorie settings, resolved once and applied to any day.
    struct GoalSettings {
        var planningMode: CaloriePlanningMode
        var goalType: ContentView.GoalType
        var deficitCalories: Int
        var surplusCalories: Int
        /// The deficit or surplus on the days that have their own, if any do.
        var weekendCalories: Int?
        /// Those days. See `GoalDays`.
        var weekendDays = GoalDays.weekend
        var fixedGoalCalories: Int
        /// Burned and goal before calorie balance; used only in weight-goal mode.
        var weightGoalTDEE: Int
        var weightGoalCalories: Int
        var saveUp: SaveUpPlan?
        var breakPlan: BreakPlan?

        /// A fixed goal doesn't follow what is burned, so there is nothing to take a break from.
        var usableBreak: BreakPlan? {
            planningMode == .weightGoal || goalType != .fixed ? breakPlan : nil
        }

        func isOnBreak(on identifier: String) -> Bool { usableBreak?.contains(identifier) == true }

        /// A break counts as maintaining: a surplus of zero.
        func goalType(on identifier: String) -> ContentView.GoalType {
            isOnBreak(on: identifier) ? .surplus : goalType
        }

        /// Planned deficit or surplus for a day.
        func plannedAmount(on identifier: String) -> Int {
            guard goalType != .fixed, !isOnBreak(on: identifier) else { return 0 }
            if let weekendCalories,
               let date = CalorieModelEngine.date(fromDayIdentifier: identifier),
               GoalDays.contains(weekendDays, CalorieModelEngine.calendar.component(.weekday, from: date)) {
                return weekendCalories
            }
            return goalType == .surplus ? surplusCalories : deficitCalories
        }

        func goal(burned: Int, on identifier: String, balance: CalorieBalanceState) -> Int {
            let saving = saveUp?.change(on: identifier) ?? 0
            if isOnBreak(on: identifier) {
                return max((planningMode == .weightGoal ? weightGoalTDEE : burned) + saving, 1)
            }
            let adjustment = (balance.isEnabled ? balance.dailyAdjustmentCalories : 0) - saving
            if planningMode == .weightGoal {
                return max(weightGoalCalories - adjustment, 1)
            }
            switch goalType {
            case .fixed: return max(fixedGoalCalories, 1)
            case .surplus: return max(burned + plannedAmount(on: identifier) - adjustment, 1)
            case .deficit: return max(burned - plannedAmount(on: identifier) - adjustment, 1)
            }
        }
    }

    struct WeightGoalPlan {
        let tdee: Int
        let calories: Int
        let goalType: ContentView.GoalType
    }

    static func weightGoalPlan(state: WeightGoalState, bmr: Int, profileWeightPounds: Int?) -> WeightGoalPlan {
        let estimate = state.estimatedTDEECalories
            ?? AdaptiveWeightGoalEngine.initialTDEE(bmrCalories: bmr, activityLevel: state.activityLevel)
        let tdee = max(Int(estimate.rounded()), 1)
        let trendWeight = state.trendWeightPounds
            ?? profileWeightPounds.map(Double.init)
            ?? Double(defaultWeightPounds)
        let limit = AdaptiveWeightGoalEngine.maximumWeeklyChangePounds
        let requested = state.weeklyChangePounds ?? state.weeklyRateFraction * max(trendWeight, 1)
        let weeklyChange = min(max(requested, -limit), limit)
        let calories = AdaptiveWeightGoalEngine.suggestedCalories(
            tdeeCalories: Double(tdee),
            trendWeightPounds: trendWeight,
            requestedWeeklyChangePounds: weeklyChange,
            bmrCalories: bmr
        )
        let goalType: ContentView.GoalType = weeklyChange > 0.0001 ? .surplus : (weeklyChange < -0.0001 ? .deficit : .fixed)
        return WeightGoalPlan(tdee: tdee, calories: calories, goalType: goalType)
    }

    // MARK: Next day

    /// What tomorrow looks like before any food or activity. The widget switches to this at
    /// midnight without needing the app to run. `earlierBreakOver` is what the break's days before
    /// this one went over by.
    static func nextDayBaseline(
        after identifier: String,
        consumed: Int,
        goal: Int,
        burned: Int,
        baselineBurned: Int,
        settings: GoalSettings,
        balance: CalorieBalanceState,
        earlierBreakOver: Int = 0
    ) -> (goal: Int, burned: Int)? {
        guard let nextDay = dayIdentifier(after: identifier) else { return nil }
        var nextBalance = balance
        nextBalance.applyCompletedDay(
            identifier, consumed: consumed, goal: goal, burned: burned, isCutting: settings.goalType == .deficit,
            isPaused: settings.isOnBreak(on: identifier)
        )
        if let plan = settings.usableBreak, plan.contains(identifier) {
            let over = earlierBreakOver + BreakPlan.difference(consumed: consumed, goal: goal)
            nextBalance.settleBreak(plan, over: over, today: nextDay)
        }
        let nextBurned = settings.planningMode == .weightGoal ? settings.weightGoalTDEE : baselineBurned
        return (settings.goal(burned: nextBurned, on: nextDay, balance: nextBalance), nextBurned)
    }
}

extension CalorieBalanceState {
    /// Rolls a finished day into the balance. Each day counts once, even if the device's day moves
    /// backward while traveling. Returns whether anything changed.
    @discardableResult
    mutating func applyCompletedDay(
        _ identifier: String,
        consumed: Int,
        goal: Int,
        burned: Int,
        isCutting: Bool,
        isPaused: Bool = false
    ) -> Bool {
        if let lastObservedDayIdentifier, lastObservedDayIdentifier >= identifier { return false }
        if isPaused {
            // A day on a break neither adds to the balance nor pays any of it off. See `settleBreak`.
            lastObservedDayIdentifier = identifier
            lastObservedDifferenceCalories = 0
            return true
        }

        let contribution = Self.completedDayContribution(
            consumed: consumed, goal: goal, burned: burned, isCutting: isCutting,
            countsOverGoal: countsOverGoal
        )
        let capped = Self.cappedBalance(Self.proposedBalance(
            remaining: remainingBalanceCalories,
            appliedAdjustment: isEnabled ? dailyAdjustmentCalories : 0,
            contribution: contribution,
            isCutting: isCutting
        ))
        lastObservedDayIdentifier = identifier
        lastObservedDifferenceCalories = contribution
        lastObservedCountsOverGoal = countsOverGoal
        // Calories dropped from a balance that has since been paid off are old news.
        if abs(remainingBalanceCalories) < Self.minimumDailyAdjustment { droppedBalanceCalories = 0 }
        droppedBalanceCalories += capped.dropped
        remainingBalanceCalories = capped.balance
        if isEnabled { lastAppliedDayIdentifier = identifier }
        return true
    }

    /// Counts the last finished day again after its food changed. Days before it are already part of
    /// a balance that has been paid down since, so they are left alone.
    mutating func recountLastDay(
        _ identifier: String, consumed: Int, goal: Int, burned: Int, isCutting: Bool, isPaused: Bool = false
    ) {
        guard lastObservedDayIdentifier == identifier, !isPaused else { return }
        let contribution = Self.completedDayContribution(
            consumed: consumed, goal: goal, burned: burned, isCutting: isCutting,
            countsOverGoal: lastObservedCountsOverGoal
        )
        guard contribution != lastObservedDifferenceCalories else { return }
        let balance = remainingBalanceCalories - lastObservedDifferenceCalories + contribution
        remainingBalanceCalories = Self.cappedBalance(isCutting ? max(balance, 0) : balance).balance
        lastObservedDifferenceCalories = contribution
    }

    /// The same balance, whatever is chosen for the days after it.
    func isSameBalance(as other: CalorieBalanceState) -> Bool {
        var other = other
        other.countsOverGoal = countsOverGoal
        return self == other
    }

    /// Of two synced copies, keeps the one that has counted the most recent day.
    static func moreCurrent(primary: CalorieBalanceState, secondary: CalorieBalanceState) -> CalorieBalanceState {
        guard let primaryDay = primary.lastObservedDayIdentifier,
              let secondaryDay = secondary.lastObservedDayIdentifier,
              secondaryDay > primaryDay else { return primary }
        return secondary
    }
}

/// A day that was closed out using the last burn the app happened to see. Activity after that
/// update is missing until Health is read again for the whole day.
///
/// It is saved, so a correction that can't run yet (locked phone, app closed) still happens later.
struct CompletedDayCorrection: Codable, Equatable {
    let dayIdentifier: String
    let balanceBefore: CalorieBalanceState
    let balanceAfter: CalorieBalanceState
    /// The same, for the adjustment method that isn't in use.
    var otherBefore: CalorieBalanceState?
    var otherAfter: CalorieBalanceState?

    private static let key = "pendingCompletedDayCorrection"

    static func load(defaults: UserDefaults = .standard) -> CompletedDayCorrection? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }

    /// Final totals for a day. Burn only goes up as a day goes on, so a lower reading means Health
    /// is missing data and the saved total stands.
    static func totals(
        savedGoal: Int,
        savedBurned: Int,
        fullDayBurned: Int,
        goalType: ContentView.GoalType
    ) -> (goal: Int, burned: Int) {
        let extra = max(fullDayBurned - savedBurned, 0)
        return (goalType == .fixed ? savedGoal : savedGoal + extra, savedBurned + extra)
    }

    /// The balance recalculated with final totals. Left alone if it changed since the day was
    /// closed out, for example because the user reset it.
    func correctedBalance(
        current: CalorieBalanceState,
        consumed: Int,
        goal: Int,
        burned: Int,
        isCutting: Bool,
        isPaused: Bool = false
    ) -> CalorieBalanceState {
        guard current.isSameBalance(as: balanceAfter) else { return current }
        var corrected = balanceBefore
        corrected.applyCompletedDay(
            dayIdentifier, consumed: consumed, goal: goal, burned: burned, isCutting: isCutting, isPaused: isPaused
        )
        corrected.countsOverGoal = current.countsOverGoal
        return corrected
    }
}
