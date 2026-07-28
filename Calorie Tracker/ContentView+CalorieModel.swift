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
        if bmrSource == .bodyDetails, manualBodyProfile.isComplete {
            return HealthKitService.SyncedProfile(
                age: manualBodyProfile.age,
                sex: manualBodyProfile.sex,
                heightFeet: manualBodyProfile.heightFeet,
                heightInches: manualBodyProfile.heightInches,
                weightPounds: manualBodyProfile.weightPounds
            )
        }
        if isCurrentDevicePrimaryHealthSource {
            if let profile = healthKitService.profile {
                return profile
            }
            if let cloudSyncedHealthProfile {
                return cloudSyncedHealthProfile
            }
        } else {
            if let cloudSyncedHealthProfile {
                return cloudSyncedHealthProfile
            }
            if storedPrimaryHealthSourceDeviceID.isEmpty, let profile = healthKitService.profile {
                return profile
            }
        }
        return nil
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
        bmrSource == .bodyDetails && manualBodyProfile.isComplete
    }

    var isUsingSyncedHealthFallback: Bool {
        healthKitService.profile == nil && cloudSyncedHealthProfile != nil
    }

    var shouldUseSyncedPrimaryHealthSource: Bool {
        if storedPrimaryHealthSourceDeviceID.isEmpty {
            return currentCloudOriginDeviceType != .iphone && syncedHealthSourceDeviceType == .iphone
        }
        return !isCurrentDevicePrimaryHealthSource
    }

    var effectiveTodayHealthWorkouts: [ExerciseEntry] {
        let local = workoutsForToday(healthKitService.todayWorkouts)
        let synced = workoutsForToday(cloudSyncedTodayWorkouts)

        // Use cached primary-source workouts while local HealthKit refresh is in flight to avoid launch flicker.
        if isCurrentDevicePrimaryHealthSource {
            if local.isEmpty {
                return synced
            }
            if synced.isEmpty {
                return local
            }
            return mergedWorkoutEntries(primary: local, secondary: synced)
        }

        if shouldUseSyncedPrimaryHealthSource {
            return synced
        }

        if local.isEmpty {
            return synced
        }
        if synced.isEmpty {
            return local
        }
        return mergedWorkoutEntries(primary: local, secondary: synced)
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
        return resolvedBMRProfile.flatMap(calculatedBMR(for:)) != nil
    }
    var resolvedBMRCalories: Int {
        if bmrSource == .manual {
            return manualBMRCalories
        }
        if bmrSource == .bodyDetails {
            return calculatedBMR(for: manualBodyProfile) ?? manualBMRCalories
        }
        return resolvedBMRProfile.flatMap(calculatedBMR(for:)) ?? manualBMRCalories
    }
    var archivedSyncedBurnedCaloriesToday: Int? {
        guard shouldUseSyncedPrimaryHealthSource else { return nil }
        return dailyBurnedCalorieArchive[todayDayIdentifier]
    }

    var syncedActivityCaloriesToday: Int? {
        guard let archivedBurned = archivedSyncedBurnedCaloriesToday else { return nil }
        let effectiveOffset = (caloriePlanningMode == .calorieBased && calibrationState.isEnabled && goalType != .fixed)
            ? calibrationState.calibrationOffsetCalories
            : 0
        let baselineBurned = max(archivedBurned - effectiveOffset, 1)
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
        let totalRequestedReclassification = (exercises + effectiveTodayHealthWorkouts)
            .reduce(0) { $0 + requestedWalkingReclassification(for: $1) }
        return min(totalRequestedReclassification, activityCaloriesToday)
    }

    var effectiveActivityCaloriesToday: Int {
        max(activityCaloriesToday - reclassifiedWalkingCaloriesToday, 0)
    }

    var hasResolvedInitialLiveCalorieInputsThisLaunch: Bool {
        healthKitService.hasLoadedFreshHealthDataThisLaunch
            && stepActivityService.hasLoadedFreshStepDataThisLaunch
    }

    /// True when positive activity (steps, HealthKit workout, or manual exercise) has been
    /// recorded today. The 0-active baseline archive can exist before this becomes true.
    var activityDetectedToday: Bool {
        activityDetectedDayIdentifier == todayDayIdentifier
    }

    var hasArchivedCalorieModelToday: Bool {
        dailyCalorieGoalArchive[todayDayIdentifier] != nil
            && dailyBurnedCalorieArchive[todayDayIdentifier] != nil
    }

    /// True when we should show nil/spinner instead of a calorie value: HealthKit hasn't
    /// resolved yet and today's archived calorie model has not been initialized.
    var shouldDeferCalorieDisplay: Bool {
        // NEW ZERO-ACTIVITY BASELINE MODEL:
        // Old behavior taken out: activityDetectedToday was required before trusting
        // today's archive. A first-open 0-active baseline is now valid display data.
        !hasResolvedInitialLiveCalorieInputsThisLaunch && !hasArchivedCalorieModelToday
    }

    var exerciseCaloriesToday: Int {
        let manual = exercises.reduce(0) { $0 + $1.calories }
        let health = effectiveTodayHealthWorkouts.reduce(0) { $0 + $1.calories }
        return manual + health
    }

    var hasPositiveLiveActivityToday: Bool {
        stepActivityService.todayStepCount > 0
            || !effectiveTodayHealthWorkouts.isEmpty
            || !exercises.isEmpty
    }

    func zeroActivityDailyCalorieModel(for identifier: String) -> DailyCalorieModel {
        let bmr = resolvedBMRCalories
        if caloriePlanningMode == .weightGoal {
            let tdee = resolvedAdaptiveTDEECalories
            return DailyCalorieModel(
                bmr: bmr,
                burned: tdee,
                burnedBaseline: tdee,
                goal: adaptiveWeightGoalCalories,
                deficit: max(tdee - adaptiveWeightGoalCalories, 0),
                usesBMR: isUsingHealthDerivedBMR
            )
        }
        let dayGoalType = goalTypeForDay(identifier)
        let effectiveOffset = (caloriePlanningMode == .calorieBased && calibrationState.isEnabled && dayGoalType != .fixed)
            ? calibrationState.calibrationOffsetCalories
            : 0
        let burned = max(bmr + effectiveOffset, 1)
        let amount = deficitForDay(identifier)
        let goal: Int
        if dayGoalType == .fixed {
            goal = fixedGoalCalories
        } else if dayGoalType == .surplus {
            goal = balancedGoal(from: burned + amount, for: identifier, goalType: dayGoalType)
        } else {
            goal = balancedGoal(from: burned - amount, for: identifier, goalType: dayGoalType)
        }
        return DailyCalorieModel(
            bmr: bmr,
            burned: burned,
            burnedBaseline: max(bmr, 1),
            goal: goal,
            deficit: amount,
            usesBMR: isUsingHealthDerivedBMR
        )
    }

    var currentDailyCalorieModel: DailyCalorieModel {
        // NEW ZERO-ACTIVITY BASELINE MODEL:
        // Old behavior taken out: today's archive was only trusted after
        // activityDetectedToday was set by >0 activity. The archive is now the
        // source of truth while activity is still zero, starting with the
        // first-open-after-midnight baseline.
        let shouldUseArchive = !hasResolvedInitialLiveCalorieInputsThisLaunch
            || shouldUseSyncedPrimaryHealthSource
            || !hasPositiveLiveActivityToday
        if shouldUseArchive,
           let archivedGoal = dailyCalorieGoalArchive[todayDayIdentifier],
           let archivedBurned = dailyBurnedCalorieArchive[todayDayIdentifier] {
            if caloriePlanningMode == .weightGoal {
                let tdee = resolvedAdaptiveTDEECalories
                return DailyCalorieModel(
                    bmr: resolvedBMRCalories,
                    burned: tdee,
                    burnedBaseline: tdee,
                    goal: adaptiveWeightGoalCalories,
                    deficit: max(tdee - adaptiveWeightGoalCalories, 0),
                    usesBMR: isUsingHealthDerivedBMR
                )
            }
            let effectiveOffset = (caloriePlanningMode == .calorieBased && calibrationState.isEnabled && goalType != .fixed)
                ? calibrationState.calibrationOffsetCalories
                : 0
            let dayGoalType = goalTypeForDay(todayDayIdentifier)
            let resolvedGoal = dayGoalType == .fixed ? fixedGoalCalories : archivedGoal
            return DailyCalorieModel(
                bmr: resolvedBMRCalories,
                burned: archivedBurned,
                burnedBaseline: max(archivedBurned - effectiveOffset, 1),
                goal: resolvedGoal,
                deficit: deficitForDay(todayDayIdentifier),
                usesBMR: isUsingHealthDerivedBMR
            )
        }

        let bmr = resolvedBMRCalories
        if caloriePlanningMode == .weightGoal {
            let tdee = resolvedAdaptiveTDEECalories
            return DailyCalorieModel(
                bmr: bmr,
                burned: tdee,
                burnedBaseline: tdee,
                goal: adaptiveWeightGoalCalories,
                deficit: max(tdee - adaptiveWeightGoalCalories, 0),
                usesBMR: isUsingHealthDerivedBMR
            )
        }
        let burnedBaseline = max(bmr + effectiveActivityCaloriesToday + exerciseCaloriesToday, 1)
        let effectiveOffset = (caloriePlanningMode == .calorieBased && calibrationState.isEnabled && goalType != .fixed)
            ? calibrationState.calibrationOffsetCalories
            : 0
        let burned = max(burnedBaseline + effectiveOffset, 1)
        let dayGoalType = goalTypeForDay(todayDayIdentifier)
        let amount = deficitForDay(todayDayIdentifier)
        let goal: Int
        if dayGoalType == .fixed {
            goal = fixedGoalCalories
        } else if dayGoalType == .surplus {
            goal = balancedGoal(from: burned + amount, for: todayDayIdentifier, goalType: dayGoalType)
        } else {
            goal = balancedGoal(from: burned - amount, for: todayDayIdentifier, goalType: dayGoalType)
        }
        return DailyCalorieModel(
            bmr: bmr,
            burned: burned,
            burnedBaseline: burnedBaseline,
            goal: goal,
            deficit: amount,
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
            return (nil, "Syncing Health activity...")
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
        guard caloriePlanningMode == .weightGoal || goalType != .fixed else { return 0 }
        return calorieBalanceState.dailyAdjustmentCalories
    }

    func balancedGoal(from baseGoal: Int, for identifier: String, goalType: GoalType) -> Int {
        guard identifier == todayDayIdentifier,
              calorieBalanceState.isEnabled,
              goalType != .fixed
        else {
            return max(baseGoal, 1)
        }

        return max(baseGoal - calorieBalanceState.dailyAdjustmentCalories, 1)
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

    private func requestedWalkingReclassification(for entry: ExerciseEntry) -> Int {
        guard entry.exerciseType == .running else {
            return max(entry.reclassifiedWalkingCalories, 0)
        }

        let weightPounds = resolvedBMRProfile?.weightPounds ?? 170
        let inferredWalkingEquivalent = ExerciseCalorieService.walkingEquivalentCalories(
            type: .running,
            durationMinutes: entry.durationMinutes,
            distanceMiles: entry.distanceMiles,
            weightPounds: weightPounds
        )

        // Prefer stored value when present, but recover from stale/legacy zero values.
        return max(entry.reclassifiedWalkingCalories, inferredWalkingEquivalent)
    }

}
