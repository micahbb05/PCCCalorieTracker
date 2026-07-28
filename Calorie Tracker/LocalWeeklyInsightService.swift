import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

protocol WeeklyInsightGenerating {
    func generateWeeklyInsight(summary: WeeklyInsightSummaryPayload) async throws -> String
}

extension GeminiWeeklyInsightService: WeeklyInsightGenerating {}

final class HybridWeeklyInsightService: WeeklyInsightGenerating {
    private let localService = LocalWeeklyInsightService()
    private let fallbackService = GeminiWeeklyInsightService()

    func generateWeeklyInsight(summary: WeeklyInsightSummaryPayload) async throws -> String {
        do {
            return try await localService.generateWeeklyInsight(summary: summary)
        } catch {
            return try await fallbackService.generateWeeklyInsight(summary: summary)
        }
    }
}

final class LocalWeeklyInsightService: WeeklyInsightGenerating {
    func generateWeeklyInsight(summary: WeeklyInsightSummaryPayload) async throws -> String {
        guard FoundationModelAvailability.current(for: .weeklyInsight).isAvailable else {
            throw GeminiWeeklyInsightError.apiError("Local weekly insights are unavailable on this device.")
        }

        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else {
            throw GeminiWeeklyInsightError.apiError("Local weekly insights require iOS 26 or later.")
        }

        guard let data = try? JSONEncoder().encode(summary),
              let json = String(data: data, encoding: .utf8)
        else {
            return deterministicInsight(from: summary)
        }

        let session = LanguageModelSession(instructions: """
        You write weekly nutrition insights for a calorie tracker.
        Use only the provided JSON summary. Do not invent foods, dates, weights, or goals.
        Give concise coaching with concrete numbers and clear uncertainty when data is missing.
        Format with short markdown headings.
        Keep it under 220 words.
        """)

        let response = try await session.respond(to: """
        Weekly summary JSON:
        \(json)
        """)
        return response.content
        #else
        return deterministicInsight(from: summary)
        #endif
    }

    func deterministicInsight(from summary: WeeklyInsightSummaryPayload) -> String {
        var lines: [String] = []
        lines.append("### Overview")
        lines.append("You logged meals on \(summary.weekOverview.mealLoggedDays) of \(summary.weekOverview.daysInPeriod) days, averaging \(summary.intake.averageCaloriesIn) calories against a \(summary.intake.averageGoalCalories) calorie goal.")

        lines.append("### Calorie Pattern")
        if summary.intake.overGoalDays > 0 {
            lines.append("You were over goal on \(summary.intake.overGoalDays) day(s). The biggest overage was \(summary.intake.biggestOverage ?? 0) calories.")
        } else {
            lines.append("You stayed at or under your calorie goal throughout this window.")
        }

        lines.append("### Protein")
        if let proteinGoal = summary.macros.proteinGoalGrams {
            lines.append("Protein averaged \(summary.macros.averageProteinGrams)g, with \(summary.macros.proteinDaysHitGoal) day(s) at or above your \(proteinGoal)g goal.")
        } else {
            lines.append("Protein averaged \(summary.macros.averageProteinGrams)g across logged days.")
        }

        if let topFood = summary.intake.topFoodsOnOverGoalDays.first {
            lines.append("### Main Driver")
            lines.append("\(topFood.name) was the largest repeated calorie contributor on over-goal days.")
        }

        if summary.dataQuality.missingWeightDays > 0 || summary.dataQuality.missingMealDays > 0 {
            lines.append("### Data Quality")
            lines.append("There were \(summary.dataQuality.missingMealDays) missing meal day(s) and \(summary.dataQuality.missingWeightDays) missing weigh-in day(s), so trend guidance should be treated as directional.")
        }

        return lines.joined(separator: "\n\n")
    }
}
