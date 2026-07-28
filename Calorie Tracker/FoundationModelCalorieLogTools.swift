// Calorie Tracker 2026

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct CalorieLogOverviewTool: Tool {
    let name = "getCalorieLogOverview"
    let description = "Returns a compact overview of the user's available calorie, weight, exercise, and Quick Add history."
    let engine: CalorieLogQueryEngine

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run { engine.overview() }
    }
}

@available(iOS 26.0, *)
struct CalorieLogDailySummaryTool: Tool {
    let name = "getDailySummary"
    let description = "Returns calorie, goal, burned, net, weight, nutrient, food-entry, and exercise-entry totals for one day. Day can be YYYY-MM-DD, today, yesterday, or N days ago."
    let engine: CalorieLogQueryEngine

    @Generable
    struct Arguments {
        @Guide(description: "Day to inspect, such as 2026-07-19, today, yesterday, or 3 days ago.")
        var day: String
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run { engine.dailySummary(day: arguments.day) }
    }
}

@available(iOS 26.0, *)
struct CalorieLogMealLogsTool: Tool {
    let name = "getMealLogs"
    let description = "Returns logged foods for one day, optionally filtered to breakfast, lunch, dinner, or snack. Use this for questions like what did I eat for dinner yesterday."
    let engine: CalorieLogQueryEngine

    @Generable
    struct Arguments {
        @Guide(description: "Day to inspect, such as 2026-07-19, today, yesterday, or 3 days ago.")
        var day: String

        @Guide(description: "Meal group: breakfast, lunch, dinner, snack, all, or empty.")
        var mealGroup: String
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run { engine.mealLogs(day: arguments.day, mealGroup: arguments.mealGroup) }
    }
}

@available(iOS 26.0, *)
struct CalorieLogCalorieTrendTool: Tool {
    let name = "getCalorieTrend"
    let description = "Returns calorie intake, goal, burned, net, and over-goal trend for a date range or recent number of days."
    let engine: CalorieLogQueryEngine

    @Generable
    struct Arguments {
        @Guide(description: "Start day as YYYY-MM-DD, today, yesterday, or empty when using recentDays.")
        var startDay: String

        @Guide(description: "End day as YYYY-MM-DD, today, yesterday, or empty to use the latest available day.")
        var endDay: String

        @Guide(description: "Recent day count, for example 7, 14, 30, 90. Use 0 when start/end days are provided.")
        var recentDays: Int
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            engine.calorieTrend(
                startDay: arguments.startDay,
                endDay: arguments.endDay,
                recentDays: arguments.recentDays > 0 ? arguments.recentDays : nil
            )
        }
    }
}

@available(iOS 26.0, *)
struct CalorieLogNutrientTrendTool: Tool {
    let name = "getNutrientTrend"
    let description = "Returns a trend for a tracked nutrient key, such as g_protein, g_fat, g_carbs, g_fiber, or mg_sodium."
    let engine: CalorieLogQueryEngine

    @Generable
    struct Arguments {
        @Guide(description: "Nutrient key, such as g_protein.")
        var nutrientKey: String

        @Guide(description: "Start day as YYYY-MM-DD, today, yesterday, or empty when using recentDays.")
        var startDay: String

        @Guide(description: "End day as YYYY-MM-DD, today, yesterday, or empty to use the latest available day.")
        var endDay: String

        @Guide(description: "Recent day count, for example 7, 14, 30, 90. Use 0 when start/end days are provided.")
        var recentDays: Int
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            engine.nutrientTrend(
                nutrientKey: arguments.nutrientKey,
                startDay: arguments.startDay,
                endDay: arguments.endDay,
                recentDays: arguments.recentDays > 0 ? arguments.recentDays : nil
            )
        }
    }
}

@available(iOS 26.0, *)
struct CalorieLogWeightTrendTool: Tool {
    let name = "getWeightTrend"
    let description = "Returns weight trend, weigh-in count, start/end weight, change, weekly rate, lowest, and highest weight for a range."
    let engine: CalorieLogQueryEngine

    @Generable
    struct Arguments {
        @Guide(description: "Start day as YYYY-MM-DD, today, yesterday, or empty when using recentDays.")
        var startDay: String

        @Guide(description: "End day as YYYY-MM-DD, today, yesterday, or empty to use the latest available day.")
        var endDay: String

        @Guide(description: "Recent day count, for example 7, 14, 30, 90. Use 0 when start/end days are provided.")
        var recentDays: Int
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            engine.weightTrend(
                startDay: arguments.startDay,
                endDay: arguments.endDay,
                recentDays: arguments.recentDays > 0 ? arguments.recentDays : nil
            )
        }
    }
}

@available(iOS 26.0, *)
struct CalorieLogExerciseTrendTool: Tool {
    let name = "getExerciseTrend"
    let description = "Returns exercise sessions, minutes, calories, and breakdown by exercise type for a date range."
    let engine: CalorieLogQueryEngine

    @Generable
    struct Arguments {
        @Guide(description: "Start day as YYYY-MM-DD, today, yesterday, or empty when using recentDays.")
        var startDay: String

        @Guide(description: "End day as YYYY-MM-DD, today, yesterday, or empty to use the latest available day.")
        var endDay: String

        @Guide(description: "Recent day count, for example 7, 14, 30, 90. Use 0 when start/end days are provided.")
        var recentDays: Int
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            engine.exerciseTrend(
                startDay: arguments.startDay,
                endDay: arguments.endDay,
                recentDays: arguments.recentDays > 0 ? arguments.recentDays : nil
            )
        }
    }
}

@available(iOS 26.0, *)
struct CalorieLogTopFoodsTool: Tool {
    let name = "getTopFoods"
    let description = "Returns top logged foods by calories for a range, optionally filtered to a meal group."
    let engine: CalorieLogQueryEngine

    @Generable
    struct Arguments {
        @Guide(description: "Start day as YYYY-MM-DD, today, yesterday, or empty when using recentDays.")
        var startDay: String

        @Guide(description: "End day as YYYY-MM-DD, today, yesterday, or empty to use the latest available day.")
        var endDay: String

        @Guide(description: "Recent day count, for example 7, 14, 30, 90. Use 0 when start/end days are provided.")
        var recentDays: Int

        @Guide(description: "Meal group: breakfast, lunch, dinner, snack, all, or empty.")
        var mealGroup: String

        @Guide(description: "Maximum number of foods to return.")
        var limit: Int
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            engine.topFoods(
                startDay: arguments.startDay,
                endDay: arguments.endDay,
                recentDays: arguments.recentDays > 0 ? arguments.recentDays : nil,
                mealGroup: arguments.mealGroup,
                limit: arguments.limit
            )
        }
    }
}

@available(iOS 26.0, *)
struct CalorieLogFoodSearchTool: Tool {
    let name = "searchLoggedFoods"
    let description = "Searches raw logged foods by name over a range. Use this when the user asks about a specific food."
    let engine: CalorieLogQueryEngine

    @Generable
    struct Arguments {
        @Guide(description: "Food search query, such as cottage cheese or chicken.")
        var query: String

        @Guide(description: "Start day as YYYY-MM-DD, today, yesterday, or empty when using recentDays.")
        var startDay: String

        @Guide(description: "End day as YYYY-MM-DD, today, yesterday, or empty to use the latest available day.")
        var endDay: String

        @Guide(description: "Recent day count, for example 7, 14, 30, 90. Use 0 when start/end days are provided.")
        var recentDays: Int

        @Guide(description: "Maximum number of logged foods to return.")
        var limit: Int
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            engine.searchFoods(
                query: arguments.query,
                startDay: arguments.startDay,
                endDay: arguments.endDay,
                recentDays: arguments.recentDays > 0 ? arguments.recentDays : nil,
                limit: arguments.limit
            )
        }
    }
}
#endif
