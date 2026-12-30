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

    /// Works out what an average day burns, for a goal that stays the same every day.
    func evaluateAdaptiveWeightGoal(referenceDate: Date) {
        fillInUsualActivity()
        seedWeightGoalFromCurrentProfileIfNeeded()
        let today = todayDayIdentifier
        let isLearning = calibrationState.isEnabled
        let learned = learnedSteadyBurn(before: today)
        if let learned {
            weightGoalState.learnedBurnCalories = learned.averageBurn
            weightGoalState.learnedBurnMargin = learned.margin
            weightGoalState.trendWeightPounds = learned.pounds
            weightGoalState.qualifyingIntakeDays = learned.foodDays
            weightGoalState.qualifyingWeighIns = learned.weighIns
        }
        if !isLearning {
            // Turned on again, it goes straight to what was learned.
            weightGoalState.estimateConfidence = .starting
            weightGoalState.burnMovedOn = nil
        }
        let isGuess = weightGoalState.estimateConfidence == .starting
        if isLearning, let learned {
            let burn = AdaptiveWeightGoalEngine.burn(
                learned: Double(learned.averageBurn),
                held: isGuess ? nil : weightGoalState.estimatedTDEECalories,
                movedOn: weightGoalState.burnMovedOn, foodDays: learned.foodDays, today: today
            )
            weightGoalState.estimatedTDEECalories = burn.calories
            weightGoalState.burnMovedOn = burn.movedOn
            weightGoalState.estimateConfidence = .init(foodDays: learned.foodDays, weighIns: learned.weighIns)
        } else if isGuess {
            weightGoalState.estimatedTDEECalories = usualActivityBurn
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

    /// What usual activity alone says an average day burns.
    var usualActivityBurn: Double {
        AdaptiveWeightGoalEngine.initialTDEE(bmrCalories: resolvedBMRCalories, activityLevel: weightGoalState.activityLevel)
    }

    private func learnedSteadyBurn(before today: String) -> LearnedBurnEngine.Steady? {
        guard let first = firstFoodDay, first < today else { return nil }
        let resting = resolvedBMRCalories
        var days = learnedDays(from: first, before: today)
        // Resting burn is always known well enough, even for days Health wasn't read.
        for index in days.indices where days[index].measured == nil { days[index].measured = (resting, 0) }
        let body = resolvedBMRProfile.map {
            LearnedBurnEngine.Body(
                heightInches: Double($0.heightFeet * 12 + $0.heightInches), age: $0.age, isMale: $0.sex == .male
            )
        }
        return LearnedBurnEngine.steady(from: days, level: weightGoalState.activityLevel.multiplier, body: body)
    }

    /// Before the goal has ever been the same every day, usual activity comes from Apple Health.
    private func fillInUsualActivity() {
        guard caloriePlanningMode == .calorieBased, weightGoalState.hasPickedActivity != true else { return }
        let today = todayDayIdentifier
        let recent = adjustmentLedger.days.filter { $0.key < today }.sorted { $0.key < $1.key }.suffix(28)
        guard healthKitService.authorizationState == .connected,
              let level = TDEEActivityLevel.matching(recent.map { ($0.value.resting, $0.value.activity) }) else { return }
        weightGoalState.hasPickedActivity = false
        guard level != weightGoalState.activityLevel else { return }
        weightGoalState.activityLevel = level
        // It isn't in use, so it can start over from the new level.
        weightGoalState.estimateConfidence = .starting
        weightGoalState.estimatedTDEECalories = nil
    }

    /// Someone picked how active they usually are.
    func setUsualActivity(_ level: TDEEActivityLevel) {
        weightGoalState.activityLevel = level
        weightGoalState.hasPickedActivity = true
        // Worked out again from the new level.
        weightGoalState.estimateConfidence = .starting
        weightGoalState.estimatedTDEECalories = nil
        weightGoalState.burnMovedOn = nil
        guard hasCompletedOnboarding else { return }
        evaluateAdaptiveWeightGoal(referenceDate: Date())
    }

    var calorieBasedBurnedBaselineToday: Int {
        max(resolvedBMRCalories + effectiveActivityCaloriesToday + exerciseCaloriesToday, 1)
    }
}

extension AdaptiveEstimateConfidence {
    init(foodDays: Int, weighIns: Int) {
        self = switch (foodDays, weighIns) {
        case (..<7, _), (_, ..<3): .starting
        case (..<14, _), (_, ..<5): .low
        case (..<AdaptiveWeightGoalEngine.settlingDays, _), (_, ..<8): .medium
        default: .high
        }
    }
}
