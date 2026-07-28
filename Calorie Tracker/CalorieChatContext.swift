// Calorie Tracker 2026

import Foundation

struct CalorieChatContext: Codable, Equatable {
    struct GoalSnapshot: Codable, Equatable {
        let caloriePlanningMode: String
        let goalType: String
        let currentCalorieGoal: Int
        let currentBurnedCalories: Int
        let deficitCalories: Int
        let surplusCalories: Int
        let fixedGoalCalories: Int
        let manualBMRCalories: Int
        let proteinGoalGrams: Int?
        let trackedNutrientKeys: [String]
        let weightGoalState: WeightGoalState
    }

    struct FoodLog: Codable, Equatable {
        let name: String
        let calories: Int
        let protein: Int
        let nutrientValues: [String: Int]
        let loggedCount: Int?
        let servingAmount: Double?
        let servingUnit: String?
        let mealGroup: String
        let createdAt: Date
    }

    struct ExerciseLog: Codable, Equatable {
        let name: String
        let type: String
        let durationMinutes: Int
        let distanceMiles: Double?
        let calories: Int
        let reclassifiedWalkingCalories: Int
        let createdAt: Date
    }

    struct WeightLog: Codable, Equatable {
        let dayIdentifier: String
        let representativePounds: Double
        let selectedSampleDate: Date
        let sampleCount: Int
        let selectionMethod: String
    }

    struct DayLog: Codable, Equatable {
        let dayIdentifier: String
        let date: Date?
        let caloriesIn: Int
        let calorieGoal: Int
        let caloriesBurned: Int
        let netCalories: Int
        let nutrientTotals: [String: Int]
        let weightPounds: Double?
        let foods: [FoodLog]
        let exercises: [ExerciseLog]
    }

    struct QuickAddSnapshot: Codable, Equatable {
        let name: String
        let calories: Int
        let nutrientValues: [String: Int]
        let servingAmount: Double
        let servingUnit: String
        let lastUsedAt: Date
    }

    let generatedAt: Date
    let timeZoneIdentifier: String
    let historyDayCount: Int
    let firstDayIdentifier: String?
    let lastDayIdentifier: String?
    let goals: GoalSnapshot
    let days: [DayLog]
    let weightLogs: [WeightLog]
    let quickAddFoods: [QuickAddSnapshot]

    var totalFoodEntryCount: Int {
        days.reduce(0) { $0 + $1.foods.count }
    }

    var totalExerciseEntryCount: Int {
        days.reduce(0) { $0 + $1.exercises.count }
    }

    func promptReadyCopy(maxRawFoodEntries: Int = 900, maxRawExerciseEntries: Int = 500) -> CalorieChatContext {
        guard totalFoodEntryCount > maxRawFoodEntries || totalExerciseEntryCount > maxRawExerciseEntries else {
            return self
        }

        var remainingFoods = maxRawFoodEntries
        var remainingExercises = maxRawExerciseEntries
        let compactedDays = days.reversed().map { day -> DayLog in
            let foods: [FoodLog]
            if remainingFoods > 0 {
                foods = Array(day.foods.prefix(remainingFoods))
                remainingFoods -= foods.count
            } else {
                foods = []
            }

            let exercises: [ExerciseLog]
            if remainingExercises > 0 {
                exercises = Array(day.exercises.prefix(remainingExercises))
                remainingExercises -= exercises.count
            } else {
                exercises = []
            }

            return DayLog(
                dayIdentifier: day.dayIdentifier,
                date: day.date,
                caloriesIn: day.caloriesIn,
                calorieGoal: day.calorieGoal,
                caloriesBurned: day.caloriesBurned,
                netCalories: day.netCalories,
                nutrientTotals: day.nutrientTotals,
                weightPounds: day.weightPounds,
                foods: foods,
                exercises: exercises
            )
        }.reversed()

        return CalorieChatContext(
            generatedAt: generatedAt,
            timeZoneIdentifier: timeZoneIdentifier,
            historyDayCount: historyDayCount,
            firstDayIdentifier: firstDayIdentifier,
            lastDayIdentifier: lastDayIdentifier,
            goals: goals,
            days: Array(compactedDays),
            weightLogs: weightLogs,
            quickAddFoods: quickAddFoods
        )
    }
}

