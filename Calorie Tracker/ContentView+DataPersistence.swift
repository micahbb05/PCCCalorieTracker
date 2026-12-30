// Calorie Tracker 2026

import SwiftUI
import WidgetKit
import HealthKit

extension ContentView {

    func loadWeightGoalState() {
        guard
            !storedWeightGoalStateData.isEmpty,
            let data = storedWeightGoalStateData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(WeightGoalState.self, from: data)
        else {
            weightGoalState = .default
            seedWeightGoalFromCurrentProfileIfNeeded()
            return
        }
        weightGoalState = decoded
        seedWeightGoalFromCurrentProfileIfNeeded()
    }

    func saveWeightGoalState() {
        storeJSON(weightGoalState, in: \.storedWeightGoalStateData)
    }

    func seedWeightGoalFromCurrentProfileIfNeeded() {
        if weightGoalState.trendWeightPounds == nil {
            weightGoalState.trendWeightPounds = healthWeighIns.last?.representativePounds
                ?? effectiveHealthProfile.map { Double($0.weightPounds) }
        }
        if weightGoalState.targetWeightPounds == nil, let current = weightGoalState.trendWeightPounds {
            weightGoalState.targetWeightPounds = max(current * 0.90, 1)
        }
        if weightGoalState.estimatedTDEECalories == nil {
            weightGoalState.estimatedTDEECalories = AdaptiveWeightGoalEngine.initialTDEE(
                bmrCalories: resolvedBMRCalories,
                activityLevel: weightGoalState.activityLevel
            )
        }
    }

    func loadCalibrationState() {
        guard
            !storedCalibrationStateData.isEmpty,
            let data = storedCalibrationStateData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(CalibrationState.self, from: data)
        else {
            calibrationState = .default
            return
        }
        calibrationState = decoded
    }

    func saveCalibrationState() {
        storeJSON(calibrationState, in: \.storedCalibrationStateData)
    }

    func loadCalorieBalanceState() {
        guard
            !storedCalorieBalanceStateData.isEmpty,
            let data = storedCalorieBalanceStateData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(CalorieBalanceState.self, from: data)
        else {
            calorieBalanceState = .default
            return
        }
        calorieBalanceState = decoded
    }

    func saveCalorieBalanceState() {
        storeJSON(calorieBalanceState, in: \.storedCalorieBalanceStateData)
    }

    func resetCalorieBalance() {
        calorieBalanceState.remainingBalanceCalories = 0
        calorieBalanceState.lastAppliedDayIdentifier = nil
        calorieBalanceState.droppedBalanceCalories = 0
        calorieBalanceState.lastObservedDayIdentifier = nil
        calorieBalanceState.lastObservedDifferenceCalories = 0
        updateAdjustmentLedger { $0.otherBalance = nil }
        saveCalorieBalanceState()
        refreshTodayCalorieArchiveAfterBalanceChange()
    }

    /// Lets go of part of the current balance. Day tracking is left alone so a day that was
    /// already counted isn't counted again.
    func adjustCalorieBalance(to magnitude: Int) {
        calorieBalanceState.reduceBalance(toMagnitude: magnitude)
        updateAdjustmentLedger { $0.otherBalance?.reduceBalance(toMagnitude: magnitude) }
        saveCalorieBalanceState()
        refreshTodayCalorieArchiveAfterBalanceChange()
    }

    func refreshTodayCalorieArchiveAfterBalanceChange() {
        syncCurrentDayGoalArchive()
        syncWidgetSnapshot(force: true)
    }

    func applyCalorieBalanceForCompletedDay(_ identifier: String) {
        let dayGoalType = finishedGoalType(identifier)
        let balanceBefore = calorieBalanceState
        let didApply = calorieBalanceState.applyCompletedDay(
            identifier,
            consumed: dailyCalories(for: identifier),
            goal: calorieGoalForDay(identifier),
            burned: burnedCaloriesForDay(identifier),
            isCutting: dayGoalType == .deficit,
            isPaused: isOnBreak(identifier)
        )
        // The two methods can count a day at different times, because synced balances only replace one of them.
        let other = applyOtherBalance(for: identifier, balanceBefore: balanceBefore, isCutting: dayGoalType == .deficit)
        // After the correction is saved, which only covers this one day.
        defer { settleBreak() }
        guard didApply else { return }
        saveCalorieBalanceState()
        if caloriePlanningMode == .calorieBased, !shouldUseSyncedPrimaryHealthSource {
            CompletedDayCorrection(
                dayIdentifier: identifier, balanceBefore: balanceBefore, balanceAfter: calorieBalanceState,
                otherBefore: other.before, otherAfter: other.after
            ).save()
        }
    }

    /// Food added to or removed from a finished day changes what it left to balance.
    func recountCalorieBalance(afterChanging identifier: String) {
        guard isCurrentDevicePrimaryHealthSource else { return }
        // Any of a break's days can change what it adds.
        defer {
            if settleBreak() {
                refreshTodayCalorieArchiveAfterBalanceChange()
                pushWatchSnapshot()
            }
        }
        guard calorieBalanceState.lastObservedDayIdentifier == identifier else { return }
        let dayGoalType = finishedGoalType(identifier)
        let consumed = dailyCalories(for: identifier)
        let goal = calorieGoalForDay(identifier)
        let burned = burnedCaloriesForDay(identifier)
        let isCutting = dayGoalType == .deficit
        let balance = calorieBalanceState
        let pending = CompletedDayCorrection.load().flatMap { $0.dayIdentifier == identifier ? $0 : nil }
        let otherBalance = recountOtherBalance(for: identifier, pending: pending, isCutting: isCutting)

        if let pending, pending.balanceAfter.isSameBalance(as: balance) {
            // Still waiting on Health's final burn, so keep the correction matching the new balance.
            calorieBalanceState = pending.correctedBalance(
                current: balance, consumed: consumed, goal: goal, burned: burned, isCutting: isCutting,
                isPaused: isOnBreak(identifier)
            )
            CompletedDayCorrection(
                dayIdentifier: identifier, balanceBefore: pending.balanceBefore, balanceAfter: calorieBalanceState,
                otherBefore: pending.otherBefore, otherAfter: otherBalance
            ).save()
        } else {
            calorieBalanceState.recountLastDay(
                identifier, consumed: consumed, goal: goal, burned: burned, isCutting: isCutting,
                isPaused: isOnBreak(identifier)
            )
        }
        guard calorieBalanceState != balance else { return }
        saveCalorieBalanceState()
        refreshTodayCalorieArchiveAfterBalanceChange()
        pushWatchSnapshot()
    }

    /// Re-reads the last finished day from Health and fixes its burn, goal, and calorie balance.
    func correctCompletedDayIfNeeded() {
        guard isCurrentDevicePrimaryHealthSource else { return }
        guard !isCorrectingCompletedDay, let correction = CompletedDayCorrection.load() else { return }
        isCorrectingCompletedDay = true
        startLiveInputTimeout()
        let day = correction.dayIdentifier
        let manualExercises = exercises(forDayIdentifier: day)
        Task { @MainActor in
            defer {
                isCorrectingCompletedDay = false
                syncCurrentDayGoalArchive()
                syncWidgetSnapshot()
                pushWatchSnapshot()
            }
            do {
                let resting = resolvedBMRCalories
                let formula = try await HealthKitReader.fullDayBurned(
                    on: day,
                    bmr: resting,
                    manualExercises: manualExercises,
                    profile: resolvedBMRProfile,
                    adjustment: .none,
                    store: HKHealthStore()
                )
                // Loaded again, since food or the adjustment method can change during the read.
                applyCompletedDayCorrection(
                    CompletedDayCorrection.load() ?? correction,
                    fullDayBurned: formula.map { savedAdjustment(for: day).burned(formula: $0, resting: resting) },
                    formula: formula
                )
            } catch where HealthKitReader.isTemporarilyUnavailable(error) {
                return // Phone is locked: keep the correction for the next time the app is active.
            } catch {
                // No access to Health, so the saved total is the best there is.
            }
            CompletedDayCorrection.clear()
        }
    }

    /// The adjustment a finished day was saved with.
    func savedAdjustment(for day: String) -> BurnAdjustment {
        if adjustmentLedger.mode == .learned, let saved = adjustmentLedger.days[day]?.learned { return saved.adjustment }
        return dailyCalibrationOffsetArchive[day].map { BurnAdjustment(base: $0) } ?? burnAdjustment
    }

    private func applyCompletedDayCorrection(
        _ correction: CompletedDayCorrection,
        fullDayBurned: Int?,
        formula: Int?
    ) {
        let day = correction.dayIdentifier
        guard let fullDayBurned,
              let savedBurned = dailyBurnedCalorieArchive[day],
              let savedGoal = dailyCalorieGoalArchive[day] else { return }
        let dayGoalType = goalTypeForDay(day)
        let totals = CompletedDayCorrection.totals(
            savedGoal: savedGoal, savedBurned: savedBurned, fullDayBurned: fullDayBurned, goalType: dayGoalType
        )
        guard totals.burned != savedBurned else { return }
        dailyBurnedCalorieArchive[day] = totals.burned
        dailyCalorieGoalArchive[day] = totals.goal
        saveDailyBurnedCalorieArchive()
        saveDailyCalorieGoalArchive()
        reconcileAdjustmentDay(day, exactFormula: formula)
        refreshLearnedBurn()
        _ = recountOtherBalance(for: day, pending: correction, isCutting: dayGoalType == .deficit)
        calorieBalanceState = correction.correctedBalance(
            current: calorieBalanceState,
            consumed: dailyCalories(for: day),
            goal: totals.goal,
            burned: totals.burned,
            isCutting: dayGoalType == .deficit,
            isPaused: isOnBreak(day)
        )
        saveCalorieBalanceState()
        settleBreak()
    }

    /// Calories over on the break's days before this one, less those under.
    func breakOver(before day: String) -> Int {
        calorieGoalSettings.usableBreak?.over(
            before: day, consumed: { dailyCalories(for: $0) }, goal: { dailyCalorieGoalArchive[$0] }
        ) ?? 0
    }

    /// Brings what a break adds to both balances up to date. Returns whether the one in use changed.
    @discardableResult
    func settleBreak() -> Bool {
        guard let plan = calorieGoalSettings.usableBreak else { return false }
        let today = todayDayIdentifier
        updateAdjustmentLedger { ledger in
            let mode = ledger.mode.other, days = ledger.days
            ledger.otherBalance?.settleBreak(
                plan,
                over: plan.over(
                    before: today, consumed: { dailyCalories(for: $0) },
                    goal: { days[$0]?[mode]?.goal ?? dailyCalorieGoalArchive[$0] }
                ),
                today: today
            )
        }
        let before = calorieBalanceState
        calorieBalanceState.settleBreak(plan, over: breakOver(before: today), today: today)
        guard calorieBalanceState != before else { return false }
        saveCalorieBalanceState()
        return true
    }

    func loadHealthWeighIns() {
        guard
            !storedHealthWeighInsData.isEmpty,
            let data = storedHealthWeighInsData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([HealthWeighInDay].self, from: data)
        else {
            healthWeighIns = []
            return
        }
        healthWeighIns = decoded
    }

    func saveHealthWeighIns() {
        storeJSON(healthWeighIns, in: \.storedHealthWeighInsData)
    }

    /// Replaces the days a short Health read covers and keeps older weigh-ins, which the longer
    /// ranges on Progress need. An empty read may have failed, so it changes nothing.
    static func mergedWeighIns(saved: [HealthWeighInDay], recent: [HealthWeighInDay]) -> [HealthWeighInDay] {
        guard let first = recent.map(\.dayIdentifier).min() else { return saved }
        let read = Set(recent.map(\.dayIdentifier))
        let kept = saved.filter { $0.dayIdentifier < first || ($0.isOnlyInApp && !read.contains($0.dayIdentifier)) }
        return (kept + recent).sorted { $0.dayIdentifier < $1.dayIdentifier }
    }

    func keepRecentWeighIns(_ recent: [HealthWeighInDay]) {
        let merged = Self.mergedWeighIns(saved: healthWeighIns, recent: recent)
        guard merged != healthWeighIns else { return }
        healthWeighIns = merged
        saveHealthWeighIns()
    }

    func refreshWeightChangeComparisonIfNeeded() async {
        guard !isRefreshingWeightChangeComparison else { return }
        guard healthKitService.authorizationState == .connected else { return }

        isRefreshingWeightChangeComparison = true
        defer { isRefreshingWeightChangeComparison = false }

        let reducedWeights = await healthKitService.fetchReducedBodyMassHistory(days: nil)
        guard !reducedWeights.isEmpty else { return }

        healthWeighIns = Self.mergedWeighIns(saved: healthWeighIns.filter(\.isOnlyInApp), recent: reducedWeights)
        saveHealthWeighIns()
    }

    func loadDailyEntryArchive() {
        if storedDailyEntryArchiveData.isEmpty {
            dailyEntryArchive = migrateLegacyEntriesIfNeeded()
        } else {
            // What is saved below replaces the original, so whatever couldn't be read is kept first.
            dailyEntryArchive = readableDays(storedDailyEntryArchiveData, key: DayArchive.foodKey, current: dailyEntryArchive)
                .mapValues { normalizedEntries($0) }
            if dailyEntryArchive.isEmpty { dailyEntryArchive = migrateLegacyEntriesIfNeeded() }
        }

        loadDailyExerciseArchive()
        entries = entries(forDayIdentifier: todayDayIdentifier)
        exercises = exercises(forDayIdentifier: todayDayIdentifier)
        loadDailyCalorieGoalArchive()
        loadDailyBurnedCalorieArchive()
        loadDailyCalibrationOffsetArchive()
        loadDailyGoalTypeArchive()
        syncCurrentDayGoalArchive()
        // Sync reloads this too, and must not move the day being looked at.
        syncHistorySelection(preferToday: selectedHistoryDayIdentifier.isEmpty)
        saveDailyEntryArchive()
    }

    /// The saved days, with gaps from unreadable entries filled from what is already loaded.
    private func readableDays<Item: Codable & Identifiable>(
        _ raw: String, key: String, current: [String: [Item]]
    ) -> [String: [Item]] where Item.ID == UUID {
        guard !raw.isEmpty else { return [:] }
        guard let reading = DayArchive.read(raw, as: Item.self) else {
            UnreadableData.keep(raw, key: key)
            return current
        }
        guard reading.isDamaged else { return reading.days }
        UnreadableData.keep(raw, key: key)
        var days = reading.days
        for day in reading.damagedDays { days[day] = DayArchive.union(days[day] ?? [], current[day] ?? []) }
        return days
    }

    /// Siri and Shortcuts save food and exercise straight to storage. Picks up what they added before the copies
    /// in memory are saved over it.
    func adoptShortcutLogs() {
        guard ShortcutLogSignal.consume() else { return }
        // `entries` still holds yesterday's food until the new day has been opened.
        let shownDay = isDayRolloverPending ? lastCentralDayIdentifier : todayDayIdentifier
        let defaults = UserDefaults.standard
        if let saved = DayArchive.read(defaults.string(forKey: DayArchive.foodKey) ?? "", as: MealEntry.self) {
            var current = dailyEntryArchive
            current[shownDay] = DayArchive.union(entries, current[shownDay] ?? [])
            let added = DayArchive.additions(in: saved.days, missingFrom: current)
            if !added.isEmpty {
                dailyEntryArchive.merge(added.mapValues { normalizedEntries($0) }, uniquingKeysWith: +)
                entries += normalizedEntries(added[shownDay] ?? [])
                saveDailyEntryArchive()
            }
        }
        if let saved = DayArchive.read(defaults.string(forKey: DayArchive.exerciseKey) ?? "", as: ExerciseEntry.self) {
            var current = dailyExerciseArchive
            current[shownDay] = DayArchive.union(exercises, current[shownDay] ?? [])
            let added = DayArchive.additions(in: saved.days, missingFrom: current)
            if !added.isEmpty {
                dailyExerciseArchive.merge(added, uniquingKeysWith: +)
                exercises += added[shownDay] ?? []
                saveDailyExerciseArchive()
            }
        }
        // Logging a saved food also moves it up the list.
        loadQuickAddFoods()
    }

    func saveEntries() {
        storeJSON(entries, in: \.storedEntriesData)
    }

    func saveDailyEntryArchive() {
        storeJSON(dailyEntryArchive, in: \.storedDailyEntryArchiveData)
    }

    func loadDailyCalorieGoalArchive() {
        guard
            !storedDailyCalorieGoalArchiveData.isEmpty,
            let data = storedDailyCalorieGoalArchiveData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([String: Int].self, from: data)
        else {
            dailyCalorieGoalArchive = [:]
            return
        }

        dailyCalorieGoalArchive = decoded
    }

    func saveDailyCalorieGoalArchive() {
        storeJSON(dailyCalorieGoalArchive, in: \.storedDailyCalorieGoalArchiveData)
    }

    func loadDailyBurnedCalorieArchive() {
        guard
            !storedDailyBurnedCalorieArchiveData.isEmpty,
            let data = storedDailyBurnedCalorieArchiveData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([String: Int].self, from: data)
        else {
            dailyBurnedCalorieArchive = [:]
            return
        }

        dailyBurnedCalorieArchive = decoded
    }

    /// Background refresh saves newer totals while the app is suspended. Pick them up before
    /// using the in-memory copies, which would otherwise show and re-save older numbers.
    func adoptBackgroundCalorieArchives() {
        guard isCurrentDevicePrimaryHealthSource else { return }
        if let goals = decodedArchive(storedDailyCalorieGoalArchiveData, as: [String: Int].self) {
            dailyCalorieGoalArchive = goals
        }
        if let burned = decodedArchive(storedDailyBurnedCalorieArchiveData, as: [String: Int].self) {
            dailyBurnedCalorieArchive = burned
        }
    }

    func saveDailyBurnedCalorieArchive() {
        storeJSON(dailyBurnedCalorieArchive, in: \.storedDailyBurnedCalorieArchiveData)
    }

    func loadDailyCalibrationOffsetArchive() {
        guard
            !storedDailyCalibrationOffsetArchiveData.isEmpty,
            let data = storedDailyCalibrationOffsetArchiveData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([String: Int].self, from: data)
        else {
            dailyCalibrationOffsetArchive = [:]
            return
        }
        dailyCalibrationOffsetArchive = decoded
    }

    func saveDailyCalibrationOffsetArchive() {
        storeJSON(dailyCalibrationOffsetArchive, in: \.storedDailyCalibrationOffsetArchiveData)
    }

    func loadDailyExerciseArchive() {
        dailyExerciseArchive = readableDays(
            storedDailyExerciseArchiveData, key: DayArchive.exerciseKey, current: dailyExerciseArchive
        )
    }

    func saveDailyExerciseArchive() {
        storeJSON(dailyExerciseArchive, in: \.storedDailyExerciseArchiveData)
    }

    func loadDailyGoalTypeArchive() {
        guard
            !storedDailyGoalTypeArchiveData.isEmpty,
            let data = storedDailyGoalTypeArchiveData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            dailyGoalTypeArchive = [:]
            return
        }
        dailyGoalTypeArchive = decoded
    }

    func saveDailyGoalTypeArchive() {
        storeJSON(dailyGoalTypeArchive, in: \.storedDailyGoalTypeArchiveData)
    }

    func syncCurrentEntriesToArchive() {
        // Food logged just after midnight must not carry yesterday's list into today.
        if isDayRolloverPending {
            applyCentralTimeTransitions(forceMenuReload: false)
            return
        }
        dailyEntryArchive[todayDayIdentifier] = normalizedEntries(entries)
        dailyExerciseArchive[todayDayIdentifier] = exercises
        saveEntries()
        saveDailyEntryArchive()
        saveDailyExerciseArchive()
        syncWidgetSnapshot()
        syncHistorySelection()
    }

    func migrateLegacyEntriesIfNeeded() -> [String: [MealEntry]] {
        guard
            !storedEntriesData.isEmpty,
            let data = storedEntriesData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([MealEntry].self, from: data)
        else {
            return [:]
        }

        let normalized = normalizedEntries(decoded)
        guard !normalized.isEmpty else {
            return [:]
        }

        return [todayDayIdentifier: normalized]
    }

    func normalizedEntries(_ entries: [MealEntry]) -> [MealEntry] {
        entries.map {
            var entry = MealEntry(
                id: $0.id,
                name: MealEntry.normalizedName($0.name),
                calories: $0.calories,
                nutrientValues: $0.nutrientValues,
                loggedCount: $0.loggedCount,
                servingAmount: $0.servingAmount,
                servingUnit: $0.servingUnit,
                loggedRecipe: $0.loggedRecipe,
                createdAt: $0.createdAt,
                mealGroup: $0.mealGroup,
                timeZoneOffset: $0.timeZoneOffset,
                exactNutrition: $0.exactNutrition
            )
            entry.estimatedNutrients = $0.estimatedNutrients
            return entry
        }
    }

    func inferredLoggedItemCount(from amount: Double) -> Int { Self.inferredLoggedItemCount(from: amount) }

    static func inferredLoggedItemCount(from amount: Double) -> Int {
        let rounded = Int(amount.rounded())
        guard rounded > 1 else { return 1 }
        guard abs(amount - Double(rounded)) <= 0.05 else { return 1 }
        return rounded
    }

    func entries(forDayIdentifier identifier: String) -> [MealEntry] {
        dailyEntryArchive[identifier] ?? []
    }

    func exercises(forDayIdentifier identifier: String) -> [ExerciseEntry] {
        dailyExerciseArchive[identifier] ?? []
    }

    func currentCentralDate() -> Date {
        Date()
    }

    func centralDayIdentifier(for date: Date) -> String {
        let startOfDay = centralCalendar.startOfDay(for: date)
        let components = centralCalendar.dateComponents([.year, .month, .day], from: startOfDay)
        let year = components.year ?? 0
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    func date(fromCentralDayIdentifier identifier: String) -> Date? {
        let parts = identifier.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let components = DateComponents(timeZone: centralCalendar.timeZone, year: parts[0], month: parts[1], day: parts[2])
        return centralCalendar.date(from: components)
    }

    func monthStart(for date: Date) -> Date {
        let start = centralCalendar.startOfDay(for: date)
        let components = centralCalendar.dateComponents([.year, .month], from: start)
        return centralCalendar.date(from: components) ?? start
    }

    func syncHistorySelection(preferToday: Bool = false) {
        let today = todayDayIdentifier
        let previousSelection = selectedHistoryDayIdentifier
        if preferToday {
            selectedHistoryDayIdentifier = today
        } else if selectedHistoryDayIdentifier.isEmpty {
            selectedHistoryDayIdentifier = defaultHistorySelectionIdentifier()
        } else if dailyEntryArchive[selectedHistoryDayIdentifier] == nil && selectedHistoryDayIdentifier != today {
            selectedHistoryDayIdentifier = defaultHistorySelectionIdentifier()
        }

        // Leave the calendar on the month being viewed unless the selected day moved.
        if selectedHistoryDayIdentifier != previousSelection,
           let selectedDate = date(fromCentralDayIdentifier: selectedHistoryDayIdentifier) {
            displayedHistoryMonth = monthStart(for: selectedDate)
        }
    }

    func defaultHistorySelectionIdentifier() -> String {
        let today = todayDayIdentifier
        if let latestPast = archivedDayIdentifiers.last(where: { $0 < today }) {
            return latestPast
        }
        return today
    }

    func dailyCalories(for identifier: String) -> Int {
        entries(forDayIdentifier: identifier).reduce(0) { $0 + $1.calories }
    }

    func nutrientTotals(for identifier: String) -> [String: Int] {
        NetCarbs.totals(entries(forDayIdentifier: identifier).map(\.nutrientValues))
    }

    func calorieGoalForDay(_ identifier: String) -> Int {
        if identifier == todayDayIdentifier {
            return max(calorieGoal, 1)
        }
        if let archived = dailyCalorieGoalArchive[identifier] {
            return max(archived, 1)
        }

        let burned = burnedCaloriesForDay(identifier)
        let amount = deficitForDay(identifier)
        let dayGoalType = goalTypeForDay(identifier)
        if dayGoalType == .fixed {
            return max(fixedGoalCalories, 1)
        }
        if dayGoalType == .surplus {
            return max(burned + amount, 1)
        } else {
            return max(burned - amount, 1)
        }
    }

    func burnedCaloriesForDay(_ identifier: String) -> Int {
        if identifier == todayDayIdentifier {
            return max(burnedCaloriesToday, 1)
        }
        if let archived = dailyBurnedCalorieArchive[identifier] {
            return max(archived, 1)
        }
        if let archivedGoal = dailyCalorieGoalArchive[identifier] {
            // Older archived days only stored the intake goal. Fall back to that value as burned for compatibility.
            return max(archivedGoal, 1)
        }
        return max(manualBMRCalories, 1)
    }

    func syncCurrentDayGoalArchive() {
        guard !isDayRolloverPending else { return }
        guard isCurrentDevicePrimaryHealthSource else {
            syncWidgetSnapshot()
            return
        }
        moveToLearnedIfNeeded()
        // Health also says it isn't connected before it has been asked, so wait for its answer.
        guard healthKitService.hasFreshDataToday,
              stepActivityService.hasFreshDataToday || healthKitService.authorizationState != .connected else {
            // Only totals based on real Health data are saved; settings still reach the widget.
            syncWidgetSnapshot()
            return
        }

        let model = currentDailyCalorieModel
        dailyExerciseArchive[todayDayIdentifier] = exercises
        dailyCalorieGoalArchive[todayDayIdentifier] = model.goal
        dailyBurnedCalorieArchive[todayDayIdentifier] = model.burned
        dailyCalibrationOffsetArchive[todayDayIdentifier] = effectiveCalibrationOffset
        dailyGoalTypeArchive[todayDayIdentifier] = goalTypeForDay(todayDayIdentifier).rawValue

        saveDailyExerciseArchive()
        saveDailyCalorieGoalArchive()
        saveDailyBurnedCalorieArchive()
        saveDailyCalibrationOffsetArchive()
        saveDailyGoalTypeArchive()
        recordAdjustmentDay()

        syncWidgetSnapshot()
    }

    func syncWidgetSnapshot(force: Bool = false) {
        guard !isDayRolloverPending else { return }
        // `force` is for new-day resets, where clearing yesterday's food matters more than waiting
        // for today's activity. A secondary device shows a dash until its primary sends the goal.
        if !force, shouldDeferCalorieDisplay, !shouldUseSyncedPrimaryHealthSource {
            syncDeferredWidgetFoodSnapshot()
            return
        }
        saveWidgetSnapshot(goal: calorieGoal, burned: burnedCaloriesToday)
    }

    func syncDeferredWidgetFoodSnapshot() {
        guard
            let existing = WidgetSnapshotStore.load(),
            centralDayIdentifier(for: existing.updatedAt) == todayDayIdentifier
        else {
            return
        }

        saveWidgetSnapshot(goal: existing.goalCalories, burned: existing.burnedCalories)
    }

    func saveWidgetSnapshot(goal: Int, burned: Int) {
        let safeGoal = max(goal, 1)
        let followsPrimary = shouldUseSyncedPrimaryHealthSource
        let nextDay = CalorieModelEngine.nextDayBaseline(
            after: todayDayIdentifier,
            consumed: totalCalories,
            goal: safeGoal,
            burned: burned,
            baselineBurned: restingBurnedCalories,
            settings: calorieGoalSettings,
            balance: calorieBalanceState,
            earlierBreakOver: breakOver(before: todayDayIdentifier)
        )
        let nutrientSummaries = trackedNutrientKeys
            .filter { !NutrientCatalog.nonTrackableKeys.contains($0.lowercased()) }
            .prefix(3)
            .map { key -> WidgetCalorieSnapshot.TrackedNutrient in
                let definition = NutrientCatalog.definition(for: key)
                let total = max(totalNutrient(for: key), 0)
                let goal = max(goalForNutrient(key), 1)
                let nutrientProgress = min(max(Double(total) / Double(goal), 0), 9.99)
                return WidgetCalorieSnapshot.TrackedNutrient(
                    key: key,
                    name: definition.name,
                    unit: definition.unit,
                    total: total,
                    goal: goal,
                    progress: nutrientProgress
                )
            }
        let snapshot = WidgetCalorieSnapshot(
            updatedAt: Date(),
            consumedCalories: max(totalCalories, 0),
            goalCalories: safeGoal,
            burnedCalories: max(burned, 0),
            caloriesLeft: max(safeGoal - totalCalories, 0),
            progress: max(Double(totalCalories) / Double(safeGoal), 0),
            goalTypeRaw: goalTypeForDay(todayDayIdentifier).rawValue,
            selectedAppIconChoiceRaw: selectedAppIconChoiceRaw,
            trackedNutrients: Array(nutrientSummaries),
            nextDayGoalCalories: followsPrimary ? nil : nextDay?.goal,
            nextDayBurnedCalories: followsPrimary ? nil : nextDay?.burned,
            isGoalKnown: !(followsPrimary && shouldDeferCalorieDisplay),
            followsPrimaryDevice: followsPrimary
        )
        WidgetSnapshotStore.save(snapshot)
    }

    func menu(for venue: DiningVenue, menuType: NutrisliceMenuService.MenuType) -> NutrisliceMenu {
        venueMenus[venue]?[menuType] ?? .empty
    }

    func setMenu(_ menu: NutrisliceMenu, for venue: DiningVenue, menuType: NutrisliceMenuService.MenuType) {
        var venueCache = venueMenus[venue] ?? [:]
        venueCache[menuType] = menu
        venueMenus[venue] = venueCache
    }

    func menuSignature(for venue: DiningVenue, menuType: NutrisliceMenuService.MenuType) -> String? {
        lastLoadedMenuSignatureByVenue[venue]?[menuType]
    }

    func setMenuSignature(_ signature: String?, for venue: DiningVenue, menuType: NutrisliceMenuService.MenuType) {
        var venueCache = lastLoadedMenuSignatureByVenue[venue] ?? [:]
        venueCache[menuType] = signature
        lastLoadedMenuSignatureByVenue[venue] = venueCache
    }

    func setMenuError(_ error: String?, for venue: DiningVenue, menuType: NutrisliceMenuService.MenuType) {
        var venueCache = menuLoadErrorsByVenue[venue] ?? [:]
        if let error {
            venueCache[menuType] = error
        } else {
            venueCache.removeValue(forKey: menuType)
        }
        menuLoadErrorsByVenue[venue] = venueCache
    }

    func menuQuantities(for venue: DiningVenue, menuType: NutrisliceMenuService.MenuType) -> [String: Int] {
        selectedMenuItemQuantitiesByVenue[venue]?[menuType] ?? [:]
    }

    func setMenuQuantities(_ quantities: [String: Int], for venue: DiningVenue, menuType: NutrisliceMenuService.MenuType) {
        var venueCache = selectedMenuItemQuantitiesByVenue[venue] ?? [:]
        venueCache[menuType] = quantities
        selectedMenuItemQuantitiesByVenue[venue] = venueCache
    }

    func menuMultipliers(for venue: DiningVenue, menuType: NutrisliceMenuService.MenuType) -> [String: Double] {
        selectedMenuItemMultipliersByVenue[venue]?[menuType] ?? [:]
    }

    func setMenuMultipliers(_ multipliers: [String: Double], for venue: DiningVenue, menuType: NutrisliceMenuService.MenuType) {
        var venueCache = selectedMenuItemMultipliersByVenue[venue] ?? [:]
        venueCache[menuType] = multipliers
        selectedMenuItemMultipliersByVenue[venue] = venueCache
    }

    func loadVenueMenus() {
        if !storedVenueMenusData.isEmpty,
           let data = storedVenueMenusData.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(VenueMenuCache.self, from: data) {
            venueMenus = decoded
        } else {
            venueMenus = [:]
        }

        if !storedVenueMenuSignaturesData.isEmpty,
           let data = storedVenueMenuSignaturesData.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(VenueMenuSignatureCache.self, from: data) {
            lastLoadedMenuSignatureByVenue = decoded
        } else {
            lastLoadedMenuSignatureByVenue = [:]
        }
    }

    func saveVenueMenus() {
        // Enum-keyed dictionaries are saved as lists in no fixed order, so compare the values, not the text.
        if decodedArchive(storedVenueMenusData, as: VenueMenuCache.self) != venueMenus {
            storeJSON(venueMenus, in: \.storedVenueMenusData)
        }
        if decodedArchive(storedVenueMenuSignaturesData, as: VenueMenuSignatureCache.self) != lastLoadedMenuSignatureByVenue {
            storeJSON(lastLoadedMenuSignatureByVenue, in: \.storedVenueMenuSignaturesData)
        }
    }

    var persistentStateSnapshot: PersistentAppStateSnapshot {
        PersistentAppStateSnapshot(
            hasCompletedOnboarding: hasCompletedOnboarding,
            deficitCalories: storedDeficitCalories,
            useWeekendDeficit: useWeekendDeficit,
            weekendDeficitCalories: storedWeekendDeficitCalories,
            goalTypeRaw: goalTypeRaw,
            surplusCalories: storedSurplusCalories,
            fixedGoalCalories: storedFixedGoalCalories,
            dailyGoalTypeArchiveData: storedDailyGoalTypeArchiveData,
            proteinGoal: legacyStoredProteinGoal,
            mealEntriesData: storedEntriesData,
            trackedNutrientsData: storedTrackedNutrientsData,
            nutrientGoalsData: storedNutrientGoalsData,
            lastCentralDayIdentifier: lastCentralDayIdentifier,
            selectedAppIconChoiceRaw: selectedAppIconChoiceRaw,
            dailyEntryArchiveData: storedDailyEntryArchiveData,
            dailyCalorieGoalArchiveData: storedDailyCalorieGoalArchiveData,
            dailyBurnedCalorieArchiveData: storedDailyBurnedCalorieArchiveData,
            dailyExerciseArchiveData: storedDailyExerciseArchiveData,
            venueMenusData: storedVenueMenusData,
            venueMenuSignaturesData: storedVenueMenuSignaturesData,
            quickAddFoodsData: storedQuickAddFoodsData,
            recipesData: storedRecipesData,
            calibrationStateData: storedCalibrationStateData,
            calorieBalanceStateData: storedCalorieBalanceStateData,
            healthWeighInsData: storedHealthWeighInsData,
            cloudSyncLocalModifiedAt: cloudSyncLocalModifiedAt,
            useAIBaseServings: useAIBaseServings,
            aiPortionMeasurementPreferenceRaw: aiPortionMeasurementPreferenceRaw
        )
    }

    func applyPersistentStateSnapshot(_ snapshot: PersistentAppStateSnapshot) {
        hasCompletedOnboarding = snapshot.hasCompletedOnboarding
        storedDeficitCalories = snapshot.deficitCalories
        useWeekendDeficit = snapshot.useWeekendDeficit
        storedWeekendDeficitCalories = snapshot.weekendDeficitCalories
        goalTypeRaw = snapshot.goalTypeRaw
        storedSurplusCalories = snapshot.surplusCalories
        storedFixedGoalCalories = snapshot.fixedGoalCalories
        storedDailyGoalTypeArchiveData = snapshot.dailyGoalTypeArchiveData
        legacyStoredProteinGoal = snapshot.proteinGoal
        storedEntriesData = snapshot.mealEntriesData
        storedTrackedNutrientsData = snapshot.trackedNutrientsData
        storedNutrientGoalsData = snapshot.nutrientGoalsData
        lastCentralDayIdentifier = snapshot.lastCentralDayIdentifier
        selectedAppIconChoiceRaw = snapshot.selectedAppIconChoiceRaw
        storedDailyEntryArchiveData = snapshot.dailyEntryArchiveData
        storedDailyCalorieGoalArchiveData = snapshot.dailyCalorieGoalArchiveData
        storedDailyBurnedCalorieArchiveData = snapshot.dailyBurnedCalorieArchiveData
        storedDailyExerciseArchiveData = snapshot.dailyExerciseArchiveData
        storedVenueMenusData = snapshot.venueMenusData
        storedVenueMenuSignaturesData = snapshot.venueMenuSignaturesData
        storedQuickAddFoodsData = snapshot.quickAddFoodsData
        storedRecipesData = snapshot.recipesData
        storedCalibrationStateData = snapshot.calibrationStateData
        storedCalorieBalanceStateData = snapshot.calorieBalanceStateData
        storedHealthWeighInsData = snapshot.healthWeighInsData
        cloudSyncLocalModifiedAt = snapshot.cloudSyncLocalModifiedAt
        useAIBaseServings = snapshot.useAIBaseServings
        aiPortionMeasurementPreferenceRaw = snapshot.aiPortionMeasurementPreferenceRaw
    }

    func bootstrapPersistentStateStore() {
        let snapshot = PersistentAppStateStore.shared.bootstrapSnapshot(
            defaults: .standard,
            fallback: persistentStateSnapshot
        )
        applyPersistentStateSnapshot(snapshot)
    }

    func persistStateSnapshot() {
        PersistentAppStateStore.shared.scheduleSave { persistentStateSnapshot }
    }

    /// Saves a value only when it changed, since every write redraws the app and is checked by sync.
    func storeJSON<T: Encodable>(_ value: T, in stored: ReferenceWritableKeyPath<ContentView, String>) {
        guard let json = StableJSON.string(value), self[keyPath: stored] != json else { return }
        self[keyPath: stored] = json
        persistStateSnapshot()
    }

    var currentMenu: NutrisliceMenu {
        menu(for: selectedMenuVenue, menuType: selectedMenuType)
    }

    var currentMenuError: String? {
        menuLoadErrorsByVenue[selectedMenuVenue]?[selectedMenuType]
    }

    var excludedNutrientKeys: Set<String> {
        let threshold = 0.95
        let dynamic = Set<String>(currentMenu.nutrientNullRateByKey.compactMap { key, rate in
            let normalized = key.lowercased()
            guard normalized != "g_protein", normalized != "g_fiber", rate >= threshold else { return nil }
            return normalized
        })
        return dynamic.union(NutrientCatalog.defaultExcludedBecauseConsistentlyNull)
    }

    var availableNutrientKeys: [String] {
        var keys = Set<String>(NutrientCatalog.knownKeys)

        for line in currentMenu.lines {
            for item in line.items {
                for key in item.nutrientValues.keys where !NutrientCatalog.nonTrackableKeys.contains(key.lowercased()) {
                    keys.insert(key.lowercased())
                }
            }
        }

        for entry in entries {
            for key in entry.nutrientValues.keys where !NutrientCatalog.nonTrackableKeys.contains(key.lowercased()) {
                keys.insert(key.lowercased())
            }
        }

        for archivedEntries in dailyEntryArchive.values {
            for entry in archivedEntries {
                for key in entry.nutrientValues.keys where !NutrientCatalog.nonTrackableKeys.contains(key.lowercased()) {
                    keys.insert(key.lowercased())
                }
            }
        }

        for key in trackedNutrientKeys where !NutrientCatalog.nonTrackableKeys.contains(key.lowercased()) {
            keys.insert(key.lowercased())
        }

        keys.insert("g_protein")
        keys.subtract(excludedNutrientKeys)
        return keys.sorted { lhs, rhs in
            let lhsRank = NutrientCatalog.preferredOrder.firstIndex(of: lhs) ?? Int.max
            let rhsRank = NutrientCatalog.preferredOrder.firstIndex(of: rhs) ?? Int.max
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            let lhsName = NutrientCatalog.definition(for: lhs).name
            let rhsName = NutrientCatalog.definition(for: rhs).name
            if lhsName != rhsName {
                return lhsName < rhsName
            }
            return lhs < rhs
        }
    }

    var availableNutrients: [NutrientDefinition] {
        availableNutrientKeys.map { NutrientCatalog.definition(for: $0) }
    }

    var activeNutrients: [NutrientDefinition] {
        return trackedNutrientKeys
            .map { $0.lowercased() }
            .filter { !NutrientCatalog.nonTrackableKeys.contains($0) }
            .filter { !excludedNutrientKeys.contains($0) }
            .map { NutrientCatalog.definition(for: $0) }
    }

    /// The nutrients asked for when typing a food's numbers.
    var typedNutrients: [NutrientDefinition] { NetCarbs.typed(for: activeNutrients) }

    var manualEntryGridRows: [[ManualEntryGridField]] {
        guard !typedNutrients.isEmpty else {
            return [[.calories]]
        }

        if typedNutrients.count.isMultiple(of: 2) {
            var rows: [[ManualEntryGridField]] = [[.calories]]
            for startIndex in stride(from: 0, to: typedNutrients.count, by: 2) {
                rows.append([
                    .nutrient(typedNutrients[startIndex]),
                    .nutrient(typedNutrients[startIndex + 1])
                ])
            }
            return rows
        }

        var rows: [[ManualEntryGridField]] = [[.calories, .nutrient(typedNutrients[0])]]
        for startIndex in stride(from: 1, to: typedNutrients.count, by: 2) {
            if startIndex + 1 < typedNutrients.count {
                rows.append([
                    .nutrient(typedNutrients[startIndex]),
                    .nutrient(typedNutrients[startIndex + 1])
                ])
            } else {
                rows.append([.nutrient(typedNutrients[startIndex])])
            }
        }
        return rows
    }

    var primaryNutrient: NutrientDefinition {
        activeNutrients.first ?? NutrientCatalog.definition(for: "g_protein")
    }

    var isManualEntryEditing: Bool {
        focusedField != nil && isKeyboardVisible
    }

    var manualEntryBottomPadding: CGFloat {
        guard isManualEntryEditing else { return 140 }
        return max(124, keyboardHeight + 24)
    }

    var aiModeBottomPadding: CGFloat {
        guard isKeyboardVisible else { return 120 }
        return max(120, keyboardHeight + 32)
    }


}
