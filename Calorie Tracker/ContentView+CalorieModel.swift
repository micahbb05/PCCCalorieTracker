// Calorie Tracker 2026

import SwiftUI

extension ContentView {

    var caloriePlanningMode: CaloriePlanningMode {
        CaloriePlanningMode(rawValue: caloriePlanningModeRaw) ?? .calorieBased
    }

    var syncedHealthSourceDeviceType: CloudSyncOriginDeviceType {
        CloudSyncOriginDeviceType(rawValue: storedSyncedHealthSourceDeviceTypeRaw) ?? .unknown
    }

    var effectiveHealthProfile: HealthKitService.SyncedProfile? {
        guard isCurrentDevicePrimaryHealthSource else { return nil }
        if bmrSource == .bodyDetails, manualBodyProfile.problem == nil {
            return HealthKitService.SyncedProfile(
                age: manualBodyProfile.age,
                sex: manualBodyProfile.sex,
                heightFeet: manualBodyProfile.heightFeet,
                heightInches: manualBodyProfile.heightInches,
                weightPounds: manualBodyProfile.weightPounds
            )
        }
        return healthKitService.profile
    }

    var manualBodyProfile: BMRProfile {
        BMRProfile(
            age: storedManualProfileAge,
            sex: BMRSex(rawValue: storedManualProfileSexRaw) ?? .male,
            heightFeet: storedManualProfileHeightFeet,
            heightInches: storedManualProfileHeightInches,
            weightPounds: storedManualProfileWeightPounds
        )
    }

    var isUsingManualBodyProfile: Bool {
        bmrSource == .bodyDetails && manualBodyProfile.problem == nil
    }

    var isUsingSyncedHealthFallback: Bool { false }

    var shouldUseSyncedPrimaryHealthSource: Bool { !isCurrentDevicePrimaryHealthSource }

    var healthWorkoutChanges: HealthWorkoutChanges {
        HealthWorkoutChanges(data: storedHealthWorkoutChangesData) ?? HealthWorkoutChanges()
    }

    #if DEBUG
    /// Screen tests can't add workouts to the simulator's Health.
    private static let workoutsForTests: [ExerciseEntry]? = ProcessInfo.processInfo.environment["HEALTH_WORKOUTS"].flatMap {
        try? JSONDecoder().decode([ExerciseEntry].self, from: Data($0.utf8))
    }
    #endif

    /// Today's workouts from Health as they count, with the user's corrections.
    var effectiveTodayHealthWorkouts: [ExerciseEntry] {
        healthWorkoutChanges.applied(to: originalTodayHealthWorkouts)
    }

    /// Today's workouts from Health before any corrections, including those left out.
    var originalTodayHealthWorkouts: [ExerciseEntry] {
        guard isCurrentDevicePrimaryHealthSource else { return [] }
        #if DEBUG
        if let workouts = Self.workoutsForTests { return workoutsForToday(workouts) }
        #endif
        return workoutsForToday(healthKitService.todayWorkouts)
    }

    /// The synced copy only stands in for Health until this device has read it. Combining the two
    /// counted a workout twice whenever its calories were estimated slightly differently.
    static func effectiveWorkouts(
        local: [ExerciseEntry],
        synced: [ExerciseEntry],
        usesSyncedSource: Bool,
        hasFreshLocalData: Bool
    ) -> [ExerciseEntry] {
        if usesSyncedSource { return synced }
        return hasFreshLocalData || !local.isEmpty ? local : synced
    }

    func workoutsForToday(_ workouts: [ExerciseEntry]) -> [ExerciseEntry] {
        workouts.filter { entry in
            guard centralDayIdentifier(for: entry.createdAt) == todayDayIdentifier else { return false }
            // Walking calories are already accounted for via step activity, so skip walking workouts.
            guard entry.symbolName != "figure.walk" else { return false }
            return true
        }
    }

    var resolvedBMRProfile: BMRProfile? { effectiveHealthProfile?.bmrProfile }
    var isUsingHealthDerivedBMR: Bool {
        guard bmrSource == .automatic else { return false }
        return CalorieModelEngine.bmr(for: resolvedBMRProfile) != nil
    }
    var resolvedBMRCalories: Int {
        if bmrSource == .manual {
            return manualBMRCalories
        }
        return CalorieModelEngine.bmr(for: resolvedBMRProfile) ?? manualBMRCalories
    }
    var archivedSyncedBurnedCaloriesToday: Int? {
        guard shouldUseSyncedPrimaryHealthSource else { return nil }
        return dailyBurnedCalorieArchive[todayDayIdentifier]
    }

    var syncedActivityCaloriesToday: Int? {
        guard let archivedBurned = archivedSyncedBurnedCaloriesToday else { return nil }
        let baselineBurned = max(archivedBurned - effectiveCalibrationOffset, 1)
        let syncedExerciseCalories = exercises.reduce(0) { $0 + $1.calories }
            + effectiveTodayHealthWorkouts.reduce(0) { $0 + $1.calories }
        return max(baselineBurned - resolvedBMRCalories - syncedExerciseCalories, 0)
    }

    var activityCaloriesToday: Int {
        if let syncedActivityCaloriesToday {
            return syncedActivityCaloriesToday
        }
        return stepActivityService.estimatedCaloriesToday(profile: resolvedBMRProfile)
    }

    var reclassifiedWalkingCaloriesToday: Int {
        CalorieModelEngine.reclassifiedWalkingCalories(
            exercises: exercises + effectiveTodayHealthWorkouts,
            stepCalories: activityCaloriesToday,
            profile: resolvedBMRProfile
        )
    }

    var effectiveActivityCaloriesToday: Int {
        max(activityCaloriesToday - reclassifiedWalkingCaloriesToday, 0)
    }

    /// Steps and workouts have both been read from Health for the current day.
    var hasLiveCalorieInputsToday: Bool {
        healthKitService.hasFreshDataToday && stepActivityService.hasFreshDataToday
    }

    /// The date changed but yesterday hasn't been closed out, so `entries` still holds its food.
    var isDayRolloverPending: Bool {
        !lastCentralDayIdentifier.isEmpty && lastCentralDayIdentifier != todayDayIdentifier
    }

    /// True when any number shown would be a guess: show a placeholder instead of a value that
    /// corrects itself a moment later.
    var shouldDeferCalorieDisplay: Bool {
        if isDayRolloverPending { return true }
        if shouldUseSyncedPrimaryHealthSource {
            return dailyCalorieGoalArchive[todayDayIdentifier] == nil
                || dailyBurnedCalorieArchive[todayDayIdentifier] == nil
        }
        if liveInputTimeoutDayIdentifier == todayDayIdentifier { return false }
        // Yesterday's final burn can change the balance, and with it today's goal.
        if isCorrectingCompletedDay { return true }
        return !hasLiveCalorieInputsToday && dailyBurnedCalorieArchive[todayDayIdentifier] == nil
    }

    /// Health normally answers well under a second. If it doesn't, show the best estimate
    /// rather than a placeholder forever.
    func startLiveInputTimeout() {
        guard shouldDeferCalorieDisplay else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            liveInputTimeoutDayIdentifier = todayDayIdentifier
        }
    }

    var exerciseCaloriesToday: Int {
        let manual = exercises.reduce(0) { $0 + $1.calories }
        let health = effectiveTodayHealthWorkouts.reduce(0) { $0 + $1.calories }
        return manual + health
    }

    var calorieGoalSettings: CalorieModelEngine.GoalSettings {
        let weightGoal = weightGoalPlan
        return CalorieModelEngine.GoalSettings(
            planningMode: caloriePlanningMode,
            goalType: caloriePlanningMode == .weightGoal ? weightGoal.goalType : goalType,
            deficitCalories: deficitCalories,
            surplusCalories: surplusCalories,
            weekendCalories: useWeekendDeficit ? weekendDeficitCalories : nil,
            weekendDays: differentGoalDays,
            fixedGoalCalories: fixedGoalCalories,
            weightGoalTDEE: weightGoal.tdee,
            weightGoalCalories: weightGoal.calories,
            saveUp: SaveUpPlan(data: storedSaveUpPlanData),
            breakPlan: BreakPlan(data: storedBreakPlanData)
        )
    }

    var currentDailyCalorieModel: DailyCalorieModel {
        let today = todayDayIdentifier
        if shouldUseSyncedPrimaryHealthSource {
            let goal = dailyCalorieGoalArchive[today] ?? fixedGoalCalories
            let burned = dailyBurnedCalorieArchive[today] ?? goal
            return DailyCalorieModel(
                bmr: nil, burned: burned, burnedBaseline: burned, goal: goal,
                deficit: max(burned - goal, 0), usesBMR: false
            )
        }
        let settings = calorieGoalSettings
        let burned: Int
        let burnedBaseline: Int
        if caloriePlanningMode == .weightGoal {
            burned = settings.weightGoalTDEE
            burnedBaseline = burned
        } else if !hasLiveCalorieInputsToday || shouldUseSyncedPrimaryHealthSource,
                  let savedBurned = dailyBurnedCalorieArchive[today] {
            // Health hasn't been read yet, or another device reads it: use the last saved burn.
            burned = savedBurned
            burnedBaseline = max(savedBurned - effectiveCalibrationOffset, 1)
        } else {
            burned = CalorieModelEngine.burned(
                bmr: resolvedBMRCalories,
                stepCalories: activityCaloriesToday,
                exercises: exercises + effectiveTodayHealthWorkouts,
                profile: resolvedBMRProfile,
                adjustment: burnAdjustment
            )
            burnedBaseline = calorieBasedBurnedBaselineToday
        }
        let goal = settings.goal(burned: burned, on: today, balance: calorieBalanceState)
        return DailyCalorieModel(
            bmr: resolvedBMRCalories,
            burned: burned,
            burnedBaseline: burnedBaseline,
            goal: goal,
            deficit: caloriePlanningMode == .weightGoal ? max(burned - goal, 0) : settings.plannedAmount(on: today),
            usesBMR: isUsingHealthDerivedBMR
        )
    }
    var burnedCaloriesToday: Int { currentDailyCalorieModel.burned }
    var calorieGoal: Int { currentDailyCalorieModel.goal }
    var displayedCalorieGoal: Int? {
        shouldDeferCalorieDisplay ? nil : calorieGoal
    }
    var displayedCaloriesLeft: Int? {
        shouldDeferCalorieDisplay ? nil : caloriesLeft
    }
    var calorieHeroDisplay: (value: Int?, title: String) {
        if shouldDeferCalorieDisplay {
            return (nil, shouldUseSyncedPrimaryHealthSource ? "Waiting for your primary device" : "Syncing Health activity...")
        }

        let dayGoalType = goalTypeForDay(todayDayIdentifier)
        let consumed = totalCalories
        let goal = calorieGoal
        let burned = burnedCaloriesToday

        switch dayGoalType {
        case .deficit:
            if consumed <= goal {
                return (max(goal - consumed, 0), "Calories Left")
            }
            // The goal is above burned on a day saved up for.
            if goal > burned {
                return (consumed - goal, "Over Goal")
            }
            if consumed <= burned {
                return (max(burned - consumed, 0), "Until Burned")
            }
            return (max(consumed - burned, 0), "Over Burned")
        case .surplus:
            if consumed > goal {
                return (max(consumed - goal, 0), "Over Goal")
            }
            return (max(goal - consumed, 0), "Calories Left")
        case .fixed:
            if consumed > goal {
                return (max(consumed - goal, 0), "Over Goal")
            }
            return (max(goal - consumed, 0), "Calories Left")
        }
    }
    var displayedCalorieProgress: Double {
        shouldDeferCalorieDisplay ? 0 : calorieProgress
    }
    var calibrationOffsetCalories: Int { calibrationState.calibrationOffsetCalories }
    var calorieBalanceDailyAdjustmentCalories: Int {
        guard calorieBalanceState.isEnabled else { return 0 }
        guard caloriePlanningMode == .weightGoal || goalType != .fixed, breakPlan == nil else { return 0 }
        return calorieBalanceState.dailyAdjustmentCalories
    }

    var calibrationConfidence: CalibrationConfidence {
        let checks = max(calibrationState.dataQualityChecks, 1)
        let passRate = Double(calibrationState.dataQualityPasses) / Double(checks)
        let recent = calibrationState.recentDailyErrors.suffix(4)
        guard !recent.isEmpty else { return .low }
        let mean = recent.reduce(0, +) / Double(recent.count)
        let variance = recent.reduce(0.0) { partial, value in
            let delta = value - mean
            return partial + (delta * delta)
        } / Double(recent.count)
        let stdDev = sqrt(variance)

        if passRate >= 0.8, stdDev <= 20, recent.count >= 3 {
            return .high
        }
        if passRate >= 0.5, stdDev <= 40 {
            return .medium
        }
        return .low
    }

    var calibrationStatusText: String {
        if !calibrationState.isEnabled {
            return calibrationState.lastRunStatus == .applied ? "Learning" : "Learning — not enough data yet"
        }
        switch calibrationState.lastRunStatus {
        case .never: return "Not enough data yet"
        case .applied: return "Applied"
        case .skipped: return "Skipped"
        }
    }

    var calibrationLastRunText: String {
        guard let lastRunDate = calibrationState.lastRunDate else { return "--" }
        return lastRunDate.formatted(date: .abbreviated, time: .omitted)
    }

    var calibrationNextRunText: String {
        guard let next = nextCalibrationRunDate(from: Date()) else { return "--" }
        return next.formatted(date: .abbreviated, time: .omitted)
    }
}
