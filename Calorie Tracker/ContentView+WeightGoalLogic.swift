// Calorie Tracker 2026

import Foundation

extension ContentView {
    var weightGoalPlan: CalorieModelEngine.WeightGoalPlan {
        CalorieModelEngine.weightGoalPlan(
            state: weightGoalState,
            bmr: resolvedBMRCalories,
            profileWeightPounds: effectiveHealthProfile?.weightPounds
        )
    }

    var resolvedAdaptiveTDEECalories: Int { weightGoalPlan.tdee }

    var adaptiveWeightGoalCalories: Int {
        max(weightGoalPlan.calories - calorieBalanceDailyAdjustmentCalories, 1)
    }

    func resolvedWeeklyWeightGoalPounds(referenceWeight: Double) -> Double {
        min(
            max(
                weightGoalState.weeklyChangePounds
                    ?? weightGoalState.weeklyRateFraction * max(referenceWeight, 1),
                -AdaptiveWeightGoalEngine.maximumWeeklyChangePounds
            ),
            AdaptiveWeightGoalEngine.maximumWeeklyChangePounds
        )
    }

    var adaptiveWeightGoalProgressText: String {
        switch weightGoalState.estimateConfidence {
        case .starting:
            return "Starting estimate from your profile and activity level."
        case .low:
            return "Learning from \(weightGoalState.qualifyingWeighIns) weigh-ins and \(weightGoalState.qualifyingIntakeDays) logged days."
        case .medium:
            return "Personalized estimate; keep logging and weighing in to improve it."
        case .high:
            return "High-confidence estimate based on your recent intake and weight trend."
        }
    }

    func scheduleAdaptiveWeightGoalEvaluation(force: Bool = false) {
        guard isCurrentDevicePrimaryHealthSource else { return }
        if !force,
           let last = weightGoalState.lastEvaluationDate,
           Date().timeIntervalSince(last) < 60 * 60 * 6 {
            return
        }

        adaptiveWeightGoalEvaluationTask?.cancel()
        adaptiveWeightGoalEvaluationTask = Task(priority: .utility) {
            let weights: [HealthWeighInDay]
            if healthKitService.authorizationState == .connected {
                weights = await healthKitService.fetchReducedBodyMassHistory(days: 56)
            } else {
                weights = healthWeighIns
            }
            guard !Task.isCancelled, isCurrentDevicePrimaryHealthSource else { return }
            await MainActor.run {
                keepRecentWeighIns(weights)
                evaluateAdaptiveWeightGoal(referenceDate: Date())
            }
        }
    }

    func evaluateAdaptiveWeightGoal(referenceDate: Date) {
        seedWeightGoalFromCurrentProfileIfNeeded()
        let dayIDs = trailingDayIdentifiers(endingAt: referenceDate, count: 42, endingOffsetDays: 1)
        let intakeByDay = Dictionary(uniqueKeysWithValues: dayIDs.map { ($0, dailyCalories(for: $0)) })
        let weightByDay = Dictionary(uniqueKeysWithValues: healthWeighIns.map {
            ($0.dayIdentifier, $0.representativePounds)
        })
        let prior = weightGoalState.estimatedTDEECalories
            ?? AdaptiveWeightGoalEngine.initialTDEE(
                bmrCalories: resolvedBMRCalories,
                activityLevel: weightGoalState.activityLevel
            )

        if let result = AdaptiveWeightGoalEngine.estimateExpenditure(
            dayIDs: dayIDs,
            intakeByDay: intakeByDay,
            weightByDay: weightByDay,
            priorTDEE: prior
        ) {
            let maximumStep: Double
            switch result.confidence {
            case .high: maximumStep = 100
            case .medium: maximumStep = 75
            case .low, .starting: maximumStep = 50
            }
            let previous = weightGoalState.estimatedTDEECalories ?? result.tdeeCalories
            weightGoalState.estimatedTDEECalories = min(
                max(result.tdeeCalories, previous - maximumStep),
                previous + maximumStep
            )
            weightGoalState.trendWeightPounds = result.trendWeightPounds
            weightGoalState.estimateConfidence = result.confidence
            weightGoalState.qualifyingIntakeDays = result.loggedIntakeDays
            weightGoalState.qualifyingWeighIns = result.weighInCount
            weightGoalState.observationDayCount = result.observationDayCount
        } else {
            weightGoalState.estimateConfidence = .starting
            weightGoalState.qualifyingIntakeDays = dayIDs.filter { dailyCalories(for: $0) > 0 }.count
            weightGoalState.qualifyingWeighIns = dayIDs.filter { weightByDay[$0] != nil }.count
            weightGoalState.observationDayCount = dayIDs.count
            weightGoalState.estimatedTDEECalories = AdaptiveWeightGoalEngine.initialTDEE(
                bmrCalories: resolvedBMRCalories,
                activityLevel: weightGoalState.activityLevel
            )
        }

        weightGoalState.lastEvaluationDate = referenceDate
        weightGoalState.lastAppliedWeekID = calibrationWeekID(for: referenceDate)
        weightGoalState.mostRecentSuggestedCalories = adaptiveWeightGoalCalories
        saveWeightGoalState()
        if caloriePlanningMode == .weightGoal {
            syncCurrentDayGoalArchive()
            syncWidgetSnapshot(force: true)
            pushWatchSnapshot()
        }
    }

    var calorieBasedBurnedBaselineToday: Int {
        max(resolvedBMRCalories + effectiveActivityCaloriesToday + exerciseCaloriesToday, 1)
    }
}
