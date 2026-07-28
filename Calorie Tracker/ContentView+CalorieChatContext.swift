// Calorie Tracker 2026

import Foundation

extension ContentView {
    func makeCalorieChatContext() -> CalorieChatContext? {
        let weighInsByDay = Dictionary(
            uniqueKeysWithValues: mergedWeightLogsForChat().map { ($0.dayIdentifier, $0.representativePounds) }
        )

        let dayIDs = Set(dailyEntryArchive.keys)
            .union(dailyExerciseArchive.keys)
            .union(dailyCalorieGoalArchive.keys)
            .union(dailyBurnedCalorieArchive.keys)
            .union(weighInsByDay.keys)
            .union([todayDayIdentifier])
            .sorted()

        let days = dayIDs.compactMap { identifier -> CalorieChatContext.DayLog? in
            let foods = entries(forDayIdentifier: identifier).sorted { $0.createdAt > $1.createdAt }
            let exerciseLogs = exercises(forDayIdentifier: identifier).sorted { $0.createdAt > $1.createdAt }
            let weight = weighInsByDay[identifier]
            let caloriesIn = dailyCalories(for: identifier)
            let burned = burnedCaloriesForDay(identifier)
            let hasMeaningfulData = !foods.isEmpty || !exerciseLogs.isEmpty || weight != nil || dailyCalorieGoalArchive[identifier] != nil

            guard hasMeaningfulData else { return nil }

            return CalorieChatContext.DayLog(
                dayIdentifier: identifier,
                date: date(fromCentralDayIdentifier: identifier),
                caloriesIn: caloriesIn,
                calorieGoal: calorieGoalForDay(identifier),
                caloriesBurned: burned,
                netCalories: caloriesIn - burned,
                nutrientTotals: nutrientTotals(for: identifier),
                weightPounds: weight,
                foods: foods.map(chatFoodLog),
                exercises: exerciseLogs.map(chatExerciseLog)
            )
        }

        guard !days.isEmpty || !healthWeighIns.isEmpty || !quickAddFoods.isEmpty else {
            return nil
        }

        return CalorieChatContext(
            generatedAt: Date(),
            timeZoneIdentifier: centralCalendar.timeZone.identifier,
            historyDayCount: days.count,
            firstDayIdentifier: days.first?.dayIdentifier,
            lastDayIdentifier: days.last?.dayIdentifier,
            goals: CalorieChatContext.GoalSnapshot(
                caloriePlanningMode: caloriePlanningModeRaw,
                goalType: goalTypeRaw,
                currentCalorieGoal: calorieGoal,
                currentBurnedCalories: burnedCaloriesToday,
                deficitCalories: storedDeficitCalories,
                surplusCalories: storedSurplusCalories,
                fixedGoalCalories: fixedGoalCalories,
                manualBMRCalories: manualBMRCalories,
                proteinGoalGrams: nutrientGoals["g_protein"] ?? max(legacyStoredProteinGoal, 1),
                trackedNutrientKeys: trackedNutrientKeys,
                weightGoalState: weightGoalState
            ),
            days: days,
            weightLogs: mergedWeightLogsForChat(),
            quickAddFoods: quickAddFoods
                .sorted { $0.lastUsedAt > $1.lastUsedAt }
                .map {
                    CalorieChatContext.QuickAddSnapshot(
                        name: $0.name,
                        calories: $0.calories,
                        nutrientValues: $0.nutrientValues,
                        servingAmount: $0.servingAmount,
                        servingUnit: $0.servingUnit,
                        lastUsedAt: $0.lastUsedAt
                    )
                }
        )
    }

    private func mergedWeightLogsForChat() -> [CalorieChatContext.WeightLog] {
        let stored = healthWeighIns
        let freshByID = Dictionary(
            uniqueKeysWithValues: healthKitService.reducedBodyMassHistory.map { ($0.dayIdentifier, $0) }
        )
        let merged = stored.map { freshByID[$0.dayIdentifier] ?? $0 }
            + healthKitService.reducedBodyMassHistory.filter { fresh in
                !stored.contains { $0.dayIdentifier == fresh.dayIdentifier }
            }

        return merged
            .sorted { $0.dayIdentifier < $1.dayIdentifier }
            .map {
                CalorieChatContext.WeightLog(
                    dayIdentifier: $0.dayIdentifier,
                    representativePounds: $0.representativePounds,
                    selectedSampleDate: $0.selectedSampleDate,
                    sampleCount: $0.sampleCount,
                    selectionMethod: $0.selectionMethod.rawValue
                )
            }
    }

    private func chatFoodLog(_ entry: MealEntry) -> CalorieChatContext.FoodLog {
        CalorieChatContext.FoodLog(
            name: entry.name,
            calories: entry.calories,
            protein: entry.protein,
            nutrientValues: entry.nutrientValues,
            loggedCount: entry.loggedCount,
            servingAmount: entry.servingAmount,
            servingUnit: entry.servingUnit,
            mealGroup: entry.mealGroup.rawValue,
            createdAt: entry.createdAt
        )
    }

    private func chatExerciseLog(_ entry: ExerciseEntry) -> CalorieChatContext.ExerciseLog {
        CalorieChatContext.ExerciseLog(
            name: entry.displayTitle,
            type: entry.exerciseType.rawValue,
            durationMinutes: entry.durationMinutes,
            distanceMiles: entry.distanceMiles,
            calories: entry.calories,
            reclassifiedWalkingCalories: entry.reclassifiedWalkingCalories,
            createdAt: entry.createdAt
        )
    }
}
