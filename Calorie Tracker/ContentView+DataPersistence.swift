// Calorie Tracker 2026

import SwiftUI
import WidgetKit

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
        guard let data = try? JSONEncoder().encode(weightGoalState) else { return }
        storedWeightGoalStateData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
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
        guard let data = try? JSONEncoder().encode(calibrationState) else { return }
        storedCalibrationStateData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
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
        guard let data = try? JSONEncoder().encode(calorieBalanceState) else { return }
        storedCalorieBalanceStateData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
    }

    func resetCalorieBalance() {
        calorieBalanceState.remainingBalanceCalories = 0
        calorieBalanceState.activeWindowDays = 7
        calorieBalanceState.lastAppliedDayIdentifier = nil
        calorieBalanceState.droppedBalanceCalories = 0
        calorieBalanceState.lastObservedDayIdentifier = nil
        calorieBalanceState.lastObservedDifferenceCalories = 0
        saveCalorieBalanceState()
        refreshTodayCalorieArchiveAfterBalanceChange()
    }

    func refreshTodayCalorieArchiveAfterBalanceChange() {
        dailyCalorieGoalArchive[todayDayIdentifier] = nil
        dailyBurnedCalorieArchive[todayDayIdentifier] = nil
        syncCurrentDayGoalArchive()
        syncWidgetSnapshot(force: true)
    }

    func applyCalorieBalanceForCompletedDay(_ identifier: String) {
        guard calorieBalanceState.lastObservedDayIdentifier != identifier else { return }

        let consumed = entries(forDayIdentifier: identifier).reduce(0) { $0 + $1.calories }
        let goal = calorieGoalForDay(identifier)
        let completedDayDifference = consumed - goal
        calorieBalanceState.lastObservedDayIdentifier = identifier
        calorieBalanceState.lastObservedDifferenceCalories = completedDayDifference
        let previousDailyAdjustment = calorieBalanceState.isEnabled
            ? calorieBalanceState.dailyAdjustmentCalories
            : 0
        let remainingAfterToday = calorieBalanceState.remainingBalanceCalories - previousDailyAdjustment
        let proposedBalance = remainingAfterToday + completedDayDifference
        let resolvedWindowDays = CalorieBalanceState.resolvedWindowDays(for: proposedBalance)
        let capped = CalorieBalanceState.cappedBalance(proposedBalance, for: resolvedWindowDays)

        calorieBalanceState.remainingBalanceCalories = capped.balance
        calorieBalanceState.activeWindowDays = resolvedWindowDays
        if calorieBalanceState.isEnabled {
            calorieBalanceState.lastAppliedDayIdentifier = identifier
        }
        calorieBalanceState.droppedBalanceCalories += capped.dropped
        saveCalorieBalanceState()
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
        guard let data = try? JSONEncoder().encode(healthWeighIns) else { return }
        storedHealthWeighInsData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
    }

    func refreshWeightChangeComparisonIfNeeded() async {
        guard !isRefreshingWeightChangeComparison else { return }
        guard healthKitService.authorizationState == .connected else { return }

        isRefreshingWeightChangeComparison = true
        defer { isRefreshingWeightChangeComparison = false }

        let reducedWeights = await healthKitService.fetchReducedBodyMassHistory(days: nil)
        guard !reducedWeights.isEmpty else { return }

        healthWeighIns = reducedWeights
        saveHealthWeighIns()
    }

    func loadDailyEntryArchive() {
        if !storedDailyEntryArchiveData.isEmpty,
           let data = storedDailyEntryArchiveData.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: [MealEntry]].self, from: data) {
            dailyEntryArchive = decoded.mapValues { normalizedEntries($0) }
        } else {
            dailyEntryArchive = migrateLegacyEntriesIfNeeded()
        }

        displayedHistoryMonth = monthStart(for: Date())
        loadDailyExerciseArchive()
        entries = entries(forDayIdentifier: todayDayIdentifier)
        exercises = exercises(forDayIdentifier: todayDayIdentifier)
        loadDailyCalorieGoalArchive()
        loadDailyBurnedCalorieArchive()
        loadDailyCalibrationOffsetArchive()
        loadDailyGoalTypeArchive()
        syncCurrentDayGoalArchive()
        syncHistorySelection(preferToday: true)
        saveDailyEntryArchive()
    }

    func saveEntries() {
        guard let data = try? JSONEncoder().encode(entries) else {
            return
        }

        storedEntriesData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
    }

    func saveDailyEntryArchive() {
        guard let data = try? JSONEncoder().encode(dailyEntryArchive) else {
            return
        }
        storedDailyEntryArchiveData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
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
        guard let data = try? JSONEncoder().encode(dailyCalorieGoalArchive) else {
            return
        }
        storedDailyCalorieGoalArchiveData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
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

    func saveDailyBurnedCalorieArchive() {
        guard let data = try? JSONEncoder().encode(dailyBurnedCalorieArchive) else {
            return
        }
        storedDailyBurnedCalorieArchiveData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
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
        guard let data = try? JSONEncoder().encode(dailyCalibrationOffsetArchive) else { return }
        storedDailyCalibrationOffsetArchiveData = String(decoding: data, as: UTF8.self)
    }

    func loadDailyExerciseArchive() {
        guard
            !storedDailyExerciseArchiveData.isEmpty,
            let data = storedDailyExerciseArchiveData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([String: [ExerciseEntry]].self, from: data)
        else {
            dailyExerciseArchive = [:]
            return
        }
        dailyExerciseArchive = decoded
    }

    func saveDailyExerciseArchive() {
        guard let data = try? JSONEncoder().encode(dailyExerciseArchive) else {
            return
        }
        storedDailyExerciseArchiveData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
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
        guard let data = try? JSONEncoder().encode(dailyGoalTypeArchive) else {
            return
        }
        storedDailyGoalTypeArchiveData = String(decoding: data, as: UTF8.self)
        persistStateSnapshot()
    }

    func syncCurrentEntriesToArchive() {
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
            MealEntry(
                id: $0.id,
                name: MealEntry.normalizedName($0.name),
                calories: $0.calories,
                nutrientValues: $0.nutrientValues,
                loggedCount: $0.loggedCount,
                servingAmount: $0.servingAmount,
                servingUnit: $0.servingUnit,
                loggedRecipe: $0.loggedRecipe,
                createdAt: $0.createdAt,
                mealGroup: $0.mealGroup
            )
        }
    }

    func inferredLoggedItemCount(from amount: Double) -> Int {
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
        if preferToday {
            selectedHistoryDayIdentifier = today
        } else if selectedHistoryDayIdentifier.isEmpty {
            selectedHistoryDayIdentifier = defaultHistorySelectionIdentifier()
        } else if dailyEntryArchive[selectedHistoryDayIdentifier] == nil && selectedHistoryDayIdentifier != today {
            selectedHistoryDayIdentifier = defaultHistorySelectionIdentifier()
        }

        if let selectedDate = date(fromCentralDayIdentifier: selectedHistoryDayIdentifier) {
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

    func calculatedBMR(for profile: BMRProfile) -> Int? {
        guard profile.isComplete else { return nil }

        let weightKg = Double(profile.weightPounds) * 0.45359237
        let totalInches = (profile.heightFeet * 12) + profile.heightInches
        let heightCm = Double(totalInches) * 2.54
        let sexConstant = profile.sex == .male ? 5.0 : -161.0
        let raw = (10.0 * weightKg) + (6.25 * heightCm) - (5.0 * Double(profile.age)) + sexConstant
        return max(Int(raw.rounded()), 800)
    }

    func nutrientTotals(for identifier: String) -> [String: Int] {
        entries(forDayIdentifier: identifier).reduce(into: [:]) { partialResult, entry in
            for (key, value) in entry.nutrientValues {
                partialResult[key, default: 0] += value
            }
        }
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
        if let archived = dailyBurnedCalorieArchive[identifier] {
            return max(archived, 1)
        }
        if identifier == todayDayIdentifier {
            return max(burnedCaloriesToday, 1)
        }
        if let archivedGoal = dailyCalorieGoalArchive[identifier] {
            // Older archived days only stored the intake goal. Fall back to that value as burned for compatibility.
            return max(archivedGoal, 1)
        }
        return max(manualBMRCalories, 1)
    }

    func syncCurrentDayGoalArchive() {
        guard hasResolvedInitialLiveCalorieInputsThisLaunch else { return }

        let hasActivity = stepActivityService.todayStepCount > 0
            || !effectiveTodayHealthWorkouts.isEmpty
            || !exercises.isEmpty

        dailyExerciseArchive[todayDayIdentifier] = exercises
        let freshModel = hasActivity
            ? currentDailyCalorieModel
            : zeroActivityDailyCalorieModel(for: todayDayIdentifier)
        let freshBurned = freshModel.burned
        let freshGoal = freshModel.goal
        dailyCalorieGoalArchive[todayDayIdentifier] = freshGoal
        dailyBurnedCalorieArchive[todayDayIdentifier] = freshBurned
        dailyCalibrationOffsetArchive[todayDayIdentifier] =
            caloriePlanningMode == .calorieBased && calibrationState.isEnabled && goalType != .fixed
            ? calibrationState.calibrationOffsetCalories
            : 0
        dailyGoalTypeArchive[todayDayIdentifier] = goalTypeForDay(todayDayIdentifier).rawValue
        if hasActivity {
            activityDetectedDayIdentifier = todayDayIdentifier
        }

        saveDailyExerciseArchive()
        saveDailyCalorieGoalArchive()
        saveDailyBurnedCalorieArchive()
        saveDailyCalibrationOffsetArchive()
        saveDailyGoalTypeArchive()

        cacheTodayCalorieModel(goal: freshGoal, burned: freshBurned)
        syncWidgetSnapshot()
    }

    func ensureTodayBaselineCalorieArchiveIfNeeded() {
        guard dailyCalorieGoalArchive[todayDayIdentifier] == nil
            || dailyBurnedCalorieArchive[todayDayIdentifier] == nil
        else { return }

        // NEW ZERO-ACTIVITY BASELINE MODEL:
        // First open after midnight creates today's archive with 0 active calories.
        // Old behavior taken out: waiting for >0 activity before any archive existed.
        let baseline = zeroActivityDailyCalorieModel(for: todayDayIdentifier)
        dailyCalorieGoalArchive[todayDayIdentifier] = baseline.goal
        dailyBurnedCalorieArchive[todayDayIdentifier] = baseline.burned
        dailyCalibrationOffsetArchive[todayDayIdentifier] =
            caloriePlanningMode == .calorieBased && calibrationState.isEnabled && goalType != .fixed
            ? calibrationState.calibrationOffsetCalories
            : 0
        dailyGoalTypeArchive[todayDayIdentifier] = goalTypeForDay(todayDayIdentifier).rawValue

        saveDailyCalorieGoalArchive()
        saveDailyBurnedCalorieArchive()
        saveDailyCalibrationOffsetArchive()
        saveDailyGoalTypeArchive()

        cacheTodayCalorieModel(goal: baseline.goal, burned: baseline.burned)
    }

    func cacheTodayCalorieModel(goal: Int, burned: Int) {
        let calorieCacheComponents = centralCalendar.dateComponents([.year, .month, .day], from: centralCalendar.startOfDay(for: Date()))
        let calorieCacheDayID = String(format: "%04d-%02d-%02d", calorieCacheComponents.year ?? 0, calorieCacheComponents.month ?? 1, calorieCacheComponents.day ?? 1)
        let calorieModelCache = CachedCalorieModel(dayIdentifier: calorieCacheDayID, goal: goal, burned: burned)
        if let cacheData = try? JSONEncoder().encode(calorieModelCache) {
            UserDefaults.standard.set(String(decoding: cacheData, as: UTF8.self), forKey: "cachedTodayCalorieModel")
        }
    }

    func syncWidgetSnapshot(force: Bool = false) {
        // Don't push a BMR-only snapshot to the widget before the app itself has
        // enough live or archived data to show calories. Once today's archive has
        // been initialized, currentDailyCalorieModel is the same source the app UI
        // uses, even if fresh HealthKit inputs are still loading.
        // `force: true` bypasses this guard for new-day resets, where consumed = 0
        // is correct and we need to immediately clear yesterday's stale snapshot.
        if !force, shouldDeferCalorieDisplay {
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
        let progress = min(max(Double(totalCalories) / Double(safeGoal), 0), 1)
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
            progress: progress,
            goalTypeRaw: goalTypeForDay(todayDayIdentifier).rawValue,
            selectedAppIconChoiceRaw: selectedAppIconChoiceRaw,
            trackedNutrients: Array(nutrientSummaries)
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
        if let data = try? JSONEncoder().encode(venueMenus) {
            storedVenueMenusData = String(decoding: data, as: UTF8.self)
        }
        if let data = try? JSONEncoder().encode(lastLoadedMenuSignatureByVenue) {
            storedVenueMenuSignaturesData = String(decoding: data, as: UTF8.self)
        }
        persistStateSnapshot()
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
        PersistentAppStateStore.shared.saveSnapshot(persistentStateSnapshot)
    }

    var currentMenu: NutrisliceMenu {
        menu(for: selectedMenuVenue, menuType: selectedMenuType)
    }

    var currentMenuError: String? {
        menuLoadErrorsByVenue[selectedMenuVenue]?[selectedMenuType]
    }

    var availableMenuTypesForSelectedVenue: [NutrisliceMenuService.MenuType] {
        menuService.allMenuTypes.filter { selectedMenuVenue.supportedMenuTypes.contains($0) }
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

    var manualEntryGridRows: [[ManualEntryGridField]] {
        guard !activeNutrients.isEmpty else {
            return [[.calories]]
        }

        if activeNutrients.count.isMultiple(of: 2) {
            var rows: [[ManualEntryGridField]] = [[.calories]]
            for startIndex in stride(from: 0, to: activeNutrients.count, by: 2) {
                rows.append([
                    .nutrient(activeNutrients[startIndex]),
                    .nutrient(activeNutrients[startIndex + 1])
                ])
            }
            return rows
        }

        var rows: [[ManualEntryGridField]] = [[.calories, .nutrient(activeNutrients[0])]]
        for startIndex in stride(from: 1, to: activeNutrients.count, by: 2) {
            if startIndex + 1 < activeNutrients.count {
                rows.append([
                    .nutrient(activeNutrients[startIndex]),
                    .nutrient(activeNutrients[startIndex + 1])
                ])
            } else {
                rows.append([.nutrient(activeNutrients[startIndex])])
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
