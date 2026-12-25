import HealthKit
import SwiftUI

/// Keeps both adjustment methods up to date, so either can take over at any time.
extension ContentView {
    private var isAdjustmentApplied: Bool {
        caloriePlanningMode == .calorieBased && calibrationState.isEnabled && goalType != .fixed
    }

    /// Only the device that reads Health can work out both methods; others show the totals it syncs.
    var canChooseAdjustmentMode: Bool {
        caloriePlanningMode == .calorieBased && !shouldUseSyncedPrimaryHealthSource
    }

    /// Learned is missing until there's enough food and weight to learn from.
    var burnAdjustments: [AdjustmentMode: BurnAdjustment] {
        guard isAdjustmentApplied else { return [.weekly: .none, .learned: .none] }
        var adjustments = [AdjustmentMode.weekly: BurnAdjustment(base: calibrationState.calibrationOffsetCalories)]
        adjustments[.learned] = adjustmentLedger.learnedAdjustment
        return adjustments
    }

    var burnAdjustment: BurnAdjustment {
        let adjustments = burnAdjustments
        return adjustments[adjustmentLedger.mode] ?? adjustments[.weekly] ?? .none
    }

    /// Today's burned calories minus what the formulas alone give.
    var effectiveCalibrationOffset: Int {
        let adjustment = burnAdjustment
        guard adjustment.activityShare < 1 else { return adjustment.base }
        let formula: Int
        if !hasLiveCalorieInputsToday || shouldUseSyncedPrimaryHealthSource,
           let saved = dailyBurnedCalorieArchive[todayDayIdentifier] {
            formula = adjustment.formula(burned: saved, resting: resolvedBMRCalories)
        } else {
            formula = calorieBasedBurnedBaselineToday
        }
        return adjustment.offset(activity: formula - resolvedBMRCalories)
    }

    /// Calories burned with no activity yet.
    var restingBurnedCalories: Int {
        burnAdjustment.burned(formula: resolvedBMRCalories, resting: resolvedBMRCalories)
    }

    func updateAdjustmentLedger(_ change: (inout AdjustmentLedger) -> Void) {
        var updated = adjustmentLedger
        change(&updated)
        guard updated != adjustmentLedger else { return }
        adjustmentLedger = updated
        guard let json = StableJSON.string(updated) else { return }
        UserDefaults.standard.set(json, forKey: AdjustmentLedger.key)
    }

    /// Brings back the record of both methods from iCloud when this device has lost its own, as after reinstalling.
    func recoverAdjustmentLedger() {
        guard isCurrentDevicePrimaryHealthSource else { return }
        let defaults = UserDefaults.standard
        let own = defaults.string(forKey: AdjustmentLedger.key)
        guard let combined = AdjustmentLedger.combinedData(own, defaults.string(forKey: AdjustmentLedger.syncedKey)),
              combined != own else { return }
        defaults.set(combined, forKey: AdjustmentLedger.key)
        adjustmentLedger = .load()
        loadDailyCalibrationOffsetArchive()
        for (identifier, day) in adjustmentLedger.days where dailyCalibrationOffsetArchive[identifier] == nil {
            guard let totals = day[adjustmentLedger.mode] else { continue }
            dailyCalibrationOffsetArchive[identifier] = totals.burned - day.formula
        }
        saveDailyCalibrationOffsetArchive()
    }

    // MARK: - Each day

    /// Saves today's burned calories and goal under both methods.
    func recordAdjustmentDay() {
        guard canChooseAdjustmentMode else { return }
        let resting = resolvedBMRCalories
        let formula = calorieBasedBurnedBaselineToday
        let settings = calorieGoalSettings
        let adjustments = burnAdjustments
        let today = todayDayIdentifier
        updateAdjustmentLedger { ledger in
            var day = AdjustmentLedger.Day(resting: resting, activity: max(formula - resting, 0))
            for (mode, adjustment) in adjustments {
                let burned = adjustment.burned(formula: formula, resting: resting)
                day[mode] = .init(
                    adjustment: adjustment,
                    burned: burned,
                    goal: settings.goal(
                        burned: burned, on: today, balance: ledger.balance(for: mode, inUse: calorieBalanceState)
                    )
                )
            }
            ledger.days[today] = day
        }
    }

    /// Carries a day's latest saved totals over to the other method.
    func reconcileAdjustmentDay(_ identifier: String, exactFormula: Int? = nil) {
        guard canChooseAdjustmentMode,
              let burned = dailyBurnedCalorieArchive[identifier],
              let goal = dailyCalorieGoalArchive[identifier] else { return }
        var adjustments = burnAdjustments
        if adjustmentLedger.mode == .weekly, let offset = dailyCalibrationOffsetArchive[identifier] {
            adjustments[.weekly] = BurnAdjustment(base: offset)
        }
        updateAdjustmentLedger {
            $0.reconcile(
                identifier, burned: burned, goal: goal,
                goalFollowsBurned: goalTypeForDay(identifier) != .fixed,
                resting: resolvedBMRCalories, adjustments: adjustments, exactFormula: exactFormula
            )
        }
        if adjustmentLedger.mode == .learned, let day = adjustmentLedger.days[identifier] {
            dailyCalibrationOffsetArchive[identifier] = burned - day.formula
            saveDailyCalibrationOffsetArchive()
        }
    }

    /// Counts a finished day in the calorie balance of the method that isn't in use.
    /// Returns that balance before and after, for when Health's final count arrives.
    func applyOtherBalance(
        for identifier: String,
        balanceBefore: CalorieBalanceState,
        isCutting: Bool
    ) -> (before: CalorieBalanceState, after: CalorieBalanceState) {
        let other = adjustmentLedger.mode.other
        let before = adjustmentLedger.balance(for: other, inUse: balanceBefore)
        let totals = adjustmentLedger.days[identifier]?[other]
        var after = before
        after.applyCompletedDay(
            identifier,
            consumed: dailyCalories(for: identifier),
            goal: totals?.goal ?? calorieGoalForDay(identifier),
            burned: totals?.burned ?? burnedCaloriesForDay(identifier),
            isCutting: isCutting,
            isPaused: isOnBreak(identifier)
        )
        updateAdjustmentLedger { $0.otherBalance = after }
        return (before, after)
    }

    /// Counts the last finished day again for the method that isn't in use, after its food or burn changed.
    /// Returns the new balance.
    func recountOtherBalance(
        for identifier: String,
        pending: CompletedDayCorrection?,
        isCutting: Bool
    ) -> CalorieBalanceState? {
        guard var balance = adjustmentLedger.otherBalance else { return nil }
        let totals = adjustmentLedger.days[identifier]?[adjustmentLedger.mode.other]
        let consumed = dailyCalories(for: identifier)
        let goal = totals?.goal ?? calorieGoalForDay(identifier)
        let burned = totals?.burned ?? burnedCaloriesForDay(identifier)
        if let pending, let before = pending.otherBefore, let after = pending.otherAfter, after.isSameBalance(as: balance) {
            balance = CompletedDayCorrection(dayIdentifier: identifier, balanceBefore: before, balanceAfter: after)
                .correctedBalance(
                    current: balance, consumed: consumed, goal: goal, burned: burned, isCutting: isCutting,
                    isPaused: isOnBreak(identifier)
                )
        } else {
            balance.recountLastDay(
                identifier, consumed: consumed, goal: goal, burned: burned, isCutting: isCutting,
                isPaused: isOnBreak(identifier)
            )
        }
        updateAdjustmentLedger { $0.otherBalance = balance }
        return balance
    }

    // MARK: - Switching

    func setAdjustmentMode(_ mode: AdjustmentMode) {
        guard mode != adjustmentLedger.mode, canChooseAdjustmentMode else { return }
        guard mode == .weekly || adjustmentLedger.learnedAdjustment != nil else { return }
        if isDayRolloverPending { applyCentralTimeTransitions(forceMenuReload: false) }
        reconcileAdjustmentDay(todayDayIdentifier)

        var burned = dailyBurnedCalorieArchive
        var goals = dailyCalorieGoalArchive
        var offsets = dailyCalibrationOffsetArchive
        var balance = calorieBalanceState
        var correction = CompletedDayCorrection.load()
        updateAdjustmentLedger {
            $0.switchMode(
                burned: &burned, goals: &goals, offsets: &offsets, balance: &balance, correction: &correction
            )
        }
        dailyBurnedCalorieArchive = burned
        dailyCalorieGoalArchive = goals
        dailyCalibrationOffsetArchive = offsets
        calorieBalanceState = balance
        correction?.save()
        saveDailyBurnedCalorieArchive()
        saveDailyCalorieGoalArchive()
        saveDailyCalibrationOffsetArchive()
        saveCalorieBalanceState()
        applyAdjustmentChange()
    }

    private func applyAdjustmentChange() {
        syncCurrentDayGoalArchive()
        syncWidgetSnapshot()
        pushWatchSnapshot()
    }

    /// Another device can still send days and a balance from before the last switch.
    func restoreAdjustmentMode(balanceBefore: CalorieBalanceState, before lastDay: String) {
        guard !adjustmentLedger.switches.isEmpty, canChooseAdjustmentMode else { return }
        adjustmentLedger.restore(
            burned: &dailyBurnedCalorieArchive, goals: &dailyCalorieGoalArchive,
            offsets: &dailyCalibrationOffsetArchive, before: lastDay
        )
        saveDailyBurnedCalorieArchive()
        saveDailyCalorieGoalArchive()
        saveDailyCalibrationOffsetArchive()

        var kept = balanceBefore
        kept.isEnabled = calorieBalanceState.isEnabled
        kept.countsOverGoal = calorieBalanceState.countsOverGoal
        let other = adjustmentLedger.balance(for: adjustmentLedger.mode.other, inUse: calorieBalanceState)
        if adjustmentLedger.otherBalance != nil, calorieBalanceState == other, calorieBalanceState != kept {
            calorieBalanceState = kept
            saveCalorieBalanceState()
        }
    }

    // MARK: - Learning

    /// Works out today's estimate from every finished day.
    func refreshLearnedBurn() {
        guard canChooseAdjustmentMode else { return }
        let today = todayDayIdentifier
        let ledger = adjustmentLedger
        guard var day = firstFoodDay, day < today else { return }
        let pounds = Dictionary(
            healthWeighIns.map { ($0.dayIdentifier, $0.representativePounds) }, uniquingKeysWith: { _, last in last }
        )
        let wrongFood = Set(ledger.wrongFoodDays), shifts = Set(ledger.weightShiftDays)
        var days: [LearnedBurnEngine.Day] = []
        while day < today {
            var item = LearnedBurnEngine.Day(pounds: pounds[day], isWeightShift: shifts.contains(day))
            if let saved = ledger.days[day] { item.measured = (saved.resting, saved.activity) }
            var calories = 0, protein = 0, carbs = 0, fat = 0
            for entry in entries(forDayIdentifier: day) {
                calories += entry.calories
                protein += entry.nutrientValues["g_protein"] ?? 0
                carbs += entry.nutrientValues["g_carbs"] ?? 0
                fat += entry.nutrientValues["g_fat"] ?? 0
            }
            if calories > 0, !wrongFood.contains(day) {
                item.intake = calories
                item.digestion = LearnedBurnEngine.digestion(calories: calories, protein: protein, carbs: carbs, fat: fat)
            }
            days.append(item)
            guard let next = CalorieModelEngine.dayIdentifier(after: day) else { break }
            day = next
        }
        guard let estimate = LearnedBurnEngine.estimate(for: today, from: days) else { return }
        updateAdjustmentLedger { $0.estimate = estimate }
    }

    /// The first day with food, going back at most two years.
    private var firstFoodDay: String? {
        guard let limit = centralCalendar.date(byAdding: .year, value: -2, to: Date()) else { return nil }
        let earliest = centralDayIdentifier(for: limit)
        return dailyEntryArchive.filter { $0.key >= earliest && !$0.value.isEmpty }.keys.min()
    }

    /// Resting burn and activity for finished days, from Health. All of them the first time, then the last two
    /// weeks. Nil when Health can't be read.
    func adjustmentHistory() async -> [String: (resting: Int, activity: Int)]? {
        guard canChooseAdjustmentMode, HKHealthStore.isHealthDataAvailable(), var day = firstFoodDay else { return nil }
        let today = todayDayIdentifier
        if adjustmentLedger.hasHistory, let recent = trailingDayIdentifiers(
            endingAt: Date(), count: 14, endingOffsetDays: 1
        ).first { day = max(day, recent) }
        guard day < today, let start = CalorieModelEngine.date(fromDayIdentifier: day),
              let end = CalorieModelEngine.date(fromDayIdentifier: today) else { return nil }
        let interval = DateInterval(start: start, end: end)
        let store = HKHealthStore()
        guard let steps = try? await HealthKitReader.dailyTotals(
            for: .stepCount, unit: .count(), in: interval, store: store
        ), let distances = try? await HealthKitReader.dailyTotals(
            for: .distanceWalkingRunning, unit: .meter(), in: interval, store: store
        ), let workouts = try? await HealthKitReader.rawWorkouts(in: interval, store: store) else { return nil }

        let workoutsByDay = Dictionary(grouping: workouts) { CalorieModelEngine.dayIdentifier(for: $0.startDate) }
        let weighIns = healthWeighIns.sorted { $0.dayIdentifier < $1.dayIdentifier }
        // Each day uses the last weight known by then, as the app did at the time.
        var pounds = (weighIns.last { $0.dayIdentifier <= day } ?? weighIns.first)?.representativePounds
        let weightByDay = Dictionary(
            weighIns.map { ($0.dayIdentifier, $0.representativePounds) }, uniquingKeysWith: { _, last in last }
        )
        var history: [String: (resting: Int, activity: Int)] = [:]
        while day < today {
            pounds = weightByDay[day] ?? pounds
            // No steps at all means Health has nothing for the day, not that nothing was burned.
            if let count = steps[day] {
                var profile = resolvedBMRProfile
                if let pounds { profile?.weightPounds = Int(pounds.rounded()) }
                let resting = bmrSource == .manual
                    ? manualBMRCalories
                    : CalorieModelEngine.bmr(for: profile) ?? manualBMRCalories
                let formula = CalorieModelEngine.burned(
                    bmr: resting,
                    stepCalories: CalorieModelEngine.stepCalories(
                        steps: Int(count.rounded()), distanceMeters: distances[day] ?? 0, profile: profile
                    ),
                    exercises: exercises(forDayIdentifier: day)
                        + healthWorkoutChanges.applied(
                            to: HealthKitWorkoutMapper.makeExerciseEntries(from: workoutsByDay[day] ?? [], profile: profile)
                        ),
                    profile: profile,
                    adjustment: .none
                )
                history[day] = (resting, formula - resting)
            }
            guard let next = CalorieModelEngine.dayIdentifier(after: day) else { break }
            day = next
        }
        return history
    }

    func applyAdjustmentHistory(_ history: [String: (resting: Int, activity: Int)]?) {
        if let history, !history.isEmpty {
            updateAdjustmentLedger { ledger in
                // Tracked days already have Health's final count, which their totals are based on.
                for (day, measured) in history where ledger.days[day]?.weekly == nil && ledger.days[day]?.learned == nil {
                    ledger.days[day] = .init(resting: measured.resting, activity: measured.activity)
                }
                ledger.hasHistory = true
            }
        }
        refreshLearnedBurn()
        syncCurrentDayGoalArchive()
    }

    // MARK: - Corrections by hand

    /// Sets average burn, or goes back to learning it when nil. Active days still count for more.
    func setLearnedBurn(_ calories: Int?) {
        guard let measured = adjustmentLedger.estimate?.averageMeasured else { return }
        updateAdjustmentLedger {
            $0.setBurn = calories
            $0.setBase = calories.map { $0 - measured }
        }
        applyAdjustmentChange()
    }

    func toggleAdjustmentDay(_ day: String, in list: WritableKeyPath<AdjustmentLedger, [String]>) {
        updateAdjustmentLedger { ledger in
            if let index = ledger[keyPath: list].firstIndex(of: day) {
                ledger[keyPath: list].remove(at: index)
            } else {
                ledger[keyPath: list].append(day)
            }
        }
        refreshLearnedBurn()
        applyAdjustmentChange()
    }

    var adjustmentComparison: AdjustmentLedger.Comparison? {
        adjustmentLedger.comparison(
            before: todayDayIdentifier,
            intake: { dailyCalories(for: $0) },
            pounds: Dictionary(
                healthWeighIns.map { ($0.dayIdentifier, $0.representativePounds) }, uniquingKeysWith: { _, last in last }
            )
        )
    }
}
