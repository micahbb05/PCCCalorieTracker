import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum FoundationModelFeature: String {
    case foodMatching
    case weeklyInsight
    case quickAddClassification
    case foodIconClassification
    case recipeImport
    case chat
}

struct FoundationModelAvailability {
    let isAvailable: Bool
    let reason: String

    static func current(for feature: FoundationModelFeature) -> FoundationModelAvailability {
        if #available(iOS 26.0, *) {
            #if canImport(FoundationModels)
            switch SystemLanguageModel.default.availability {
            case .available:
                return FoundationModelAvailability(isAvailable: true, reason: "Foundation Models is available.")
            default:
                return FoundationModelAvailability(
                    isAvailable: false,
                    reason: "Foundation Models is unavailable: \(String(describing: SystemLanguageModel.default.availability))."
                )
            }
            #else
            return FoundationModelAvailability(
                isAvailable: false,
                reason: "This SDK cannot import FoundationModels."
            )
            #endif
        }
        return FoundationModelAvailability(
            isAvailable: false,
            reason: "\(feature.rawValue) requires iOS 26 or later for Foundation Models."
        )
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable(description: "A decision that chooses the best food match from app-provided candidates.")
private struct FoundationFoodMatchGeneration {
    @Guide(description: "The exact candidate id to choose, or nil if none are a safe match.")
    var selectedID: String?

    @Guide(description: "Match confidence: high, medium, or low.")
    var confidence: String

    @Guide(description: "A short explanation of why this candidate matches the user's request.")
    var reason: String
}

@available(iOS 26.0, *)
@Generable(description: "A quick add display section.")
private struct FoundationQuickAddSectionGeneration {
    @Guide(description: "One of: meal, snack, dessert.")
    var section: String
}

@available(iOS 26.0, *)
@Generable(description: "A short normalized visual seed for a food icon.")
private struct FoundationFoodIconGeneration {
    @Guide(description: "Two to five words that describe the food visually, for example chicken rice bowl.")
    var iconSeed: String
}

@available(iOS 26.0, *)
@Generable(description: "A parsed recipe draft.")
private struct FoundationRecipeDraftGeneration {
    @Generable(description: "A parsed recipe ingredient.")
    struct Ingredient {
        @Guide(description: "Ingredient name.")
        var name: String

        @Guide(description: "Ingredient amount if present.")
        var amount: Double?

        @Guide(description: "Ingredient unit if present.")
        var unit: String?
    }

    @Guide(description: "Recipe name.")
    var name: String

    @Guide(description: "Serving count if present.")
    var servingCount: Int?

    @Guide(description: "Parsed ingredients.")
    var ingredients: [Ingredient]

    @Guide(description: "Brief preparation instructions if present.")
    var instructions: String?

    @Guide(description: "Parse confidence: high, medium, or low.")
    var confidence: String
}
#endif

struct FoundationFoodMatchDecision: Codable, Equatable {
    enum Confidence: String, Codable {
        case high
        case medium
        case low
    }

    let selectedID: UUID?
    let confidence: Confidence
    let normalizedQuery: String
    let reason: String
}

struct FoundationFoodMatcher {
    func rerank(
        query: String,
        candidates: [FoodResolutionCandidate]
    ) async -> FoundationFoodMatchDecision? {
        guard FoundationModelAvailability.current(for: .foodMatching).isAvailable else {
            return nil
        }

        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return nil }

        let candidateText = candidates.map { candidate in
            """
            id: \(candidate.id.uuidString)
            name: \(candidate.food.name)
            serving: \(candidate.food.servingAmount) \(candidate.food.servingUnit)
            calories: \(candidate.food.calories)
            deterministicScore: \(String(format: "%.2f", candidate.score))
            source: \(candidate.source.rawValue)
            """
        }.joined(separator: "\n\n")

        let session = LanguageModelSession(instructions: """
        You rerank food log matches for a calorie tracking app.
        Choose only from the provided candidates.
        Prefer saved Quick Add foods over recent logs when both are plausible.
        Treat reordered words, brand omissions, abbreviations, and phrases like 2 percent versus 2% as likely matches.
        Return low confidence with no id if the food request is not represented by the candidates.
        """)

        do {
            let response = try await session.respond(
                to: """
                User food request: \(query)

                Candidates:
                \(candidateText)
                """,
                generating: FoundationFoodMatchGeneration.self
            )
            let content = response.content
            return FoundationFoodMatchDecision(
                selectedID: content.selectedID.flatMap(UUID.init(uuidString:)),
                confidence: FoundationFoodMatchDecision.Confidence(rawValue: content.confidence.lowercased()) ?? .low,
                normalizedQuery: FoodResolutionService.normalized(query),
                reason: content.reason
            )
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }
}

struct FoundationQuickAddClassifier {
    func classify(_ item: QuickAddFood) async -> QuickAddSectionClassifier.Section? {
        guard FoundationModelAvailability.current(for: .quickAddClassification).isAvailable else {
            return nil
        }

        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return nil }
        let session = LanguageModelSession(instructions: """
        Classify a saved food into exactly one section:
        meal for normal meal foods and substantial entrees,
        snack for small savory/light foods,
        dessert for sweets, baked goods, candy, ice cream, or sweet treats.
        """)

        do {
            let response = try await session.respond(
                to: """
                Name: \(item.name)
                Calories: \(item.calories)
                Protein: \(item.nutrientValues["g_protein"] ?? 0)g
                Sugar: \(max(item.nutrientValues["g_sugar"] ?? 0, item.nutrientValues["g_added_sugar"] ?? 0))g
                """,
                generating: FoundationQuickAddSectionGeneration.self
            )
            return QuickAddSectionClassifier.Section(rawValue: response.content.section.lowercased())
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }
}

struct FoundationFoodIconClassifier {
    func normalizedIconSeed(for foodName: String) async -> String? {
        guard FoundationModelAvailability.current(for: .foodIconClassification).isAvailable else {
            return nil
        }

        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return nil }
        let session = LanguageModelSession(instructions: """
        Convert a food name into a concise visual search/icon seed.
        Use concrete visible food words only. Do not include brands, calories, or serving sizes.
        """)

        do {
            let response = try await session.respond(
                to: foodName,
                generating: FoundationFoodIconGeneration.self
            )
            let normalized = FoodResolutionService.normalized(response.content.iconSeed)
            return normalized.isEmpty ? nil : normalized
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }
}

struct FoundationRecipeImportService {
    struct RecipeDraft: Codable, Equatable {
        struct IngredientDraft: Codable, Equatable {
            let name: String
            let amount: Double?
            let unit: String?
        }

        let name: String
        let servingCount: Int?
        let ingredients: [IngredientDraft]
        let instructions: String?
        let confidence: String
    }

    func importRecipe(from text: String) async throws -> RecipeDraft {
        guard FoundationModelAvailability.current(for: .recipeImport).isAvailable else {
            throw AITextMealError.apiError("Local recipe import is unavailable on this device.")
        }

        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else {
            throw AITextMealError.apiError("Local recipe import requires iOS 26 or later.")
        }
        let session = LanguageModelSession(instructions: """
        Parse pasted recipe text into a recipe draft for a calorie tracker.
        Preserve ingredient names, amounts, units, serving count, and concise instructions.
        Use nil when a value is not present instead of guessing.
        """)
        let response = try await session.respond(to: text, generating: FoundationRecipeDraftGeneration.self)
        let content = response.content
        return RecipeDraft(
            name: content.name,
            servingCount: content.servingCount,
            ingredients: content.ingredients.map {
                RecipeDraft.IngredientDraft(name: $0.name, amount: $0.amount, unit: $0.unit)
            },
            instructions: content.instructions,
            confidence: content.confidence
        )
        #else
        throw AITextMealError.apiError("Local recipe import is not enabled in this build.")
        #endif
    }
}

struct CalorieChatService {
    struct ChatResponse: Codable, Equatable {
        let text: String
        let requiresConfirmation: Bool
        let reasoningSummary: String?

        init(text: String, requiresConfirmation: Bool, reasoningSummary: String? = nil) {
            self.text = text
            self.requiresConfirmation = requiresConfirmation
            self.reasoningSummary = reasoningSummary
        }
    }

    func respond(
        to message: String,
        context: CalorieChatContext?,
        weeklyFallback: WeeklyInsightSummaryPayload?,
        progress: (String) async -> Void = { _ in }
    ) async throws -> ChatResponse {
        await progress("Checking private on-device model availability.")
        guard FoundationModelAvailability.current(for: .chat).isAvailable else {
            await progress("Using the local summary fallback because the on-device model is unavailable.")
            return ChatResponse(
                text: deterministicResponse(to: message, context: weeklyFallback),
                requiresConfirmation: false,
                reasoningSummary: deterministicReasoningSummary(
                    message: message,
                    calorieContext: context,
                    weeklyFallback: weeklyFallback,
                    modelStatus: "The on-device language model was unavailable, so I used the app's local summary fallback."
                )
            )
        }

        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else {
            await progress("Using the local summary fallback because this iOS version cannot run Foundation Models.")
            return ChatResponse(
                text: deterministicResponse(to: message, context: weeklyFallback),
                requiresConfirmation: false,
                reasoningSummary: deterministicReasoningSummary(
                    message: message,
                    calorieContext: context,
                    weeklyFallback: weeklyFallback,
                    modelStatus: "The installed iOS version cannot run Foundation Models, so I used the app's local summary fallback."
                )
            )
        }
        guard let context else {
            await progress("No detailed calorie-log context is available for this question.")
            return ChatResponse(
                text: "I need logged food, weight, or exercise history before I can analyze your data.",
                requiresConfirmation: false,
                reasoningSummary: "I checked for local log history first, but there was not enough saved food, weight, or exercise data to analyze."
            )
        }

        let engine = CalorieLogQueryEngine(context: context)
        let dateContext = engine.overview()
        await progress("Preparing private log tools for the relevant dates and metrics.")
        let session = LanguageModelSession(
            tools: [
                CalorieLogOverviewTool(engine: engine),
                CalorieLogDailySummaryTool(engine: engine),
                CalorieLogMealLogsTool(engine: engine),
                CalorieLogCalorieTrendTool(engine: engine),
                CalorieLogNutrientTrendTool(engine: engine),
                CalorieLogWeightTrendTool(engine: engine),
                CalorieLogExerciseTrendTool(engine: engine),
                CalorieLogTopFoodsTool(engine: engine),
                CalorieLogFoodSearchTool(engine: engine)
            ],
            instructions: """
        You are an in-app nutrition and body-weight data analyst.
        Answer only from Calorie Tracker data returned by tools. Do not invent foods, weights, workouts, dates, or goals.
        The current app date, yesterday, timezone, and available history range are provided in the prompt overview.
        Interpret relative dates like today, yesterday, this week, last week, and N days ago using that app date and timezone.
        Use tools before answering any question about meals, calories, nutrients, exercise, weight, trends, or specific dates.
        For multi-step questions, gather the needed tool results, compare the evidence, then answer with the conclusion and supporting numbers.
        Do not show hidden chain-of-thought or a private scratchpad. If useful, show a short "Why" or "Evidence" section with user-facing facts only.
        Prefer the narrowest tool call that answers the question:
        - For "what did I have for dinner yesterday", call getMealLogs(day: "yesterday", mealGroup: "dinner").
        - For one-day totals, call getDailySummary.
        - For weight questions, call getWeightTrend.
        - For calorie, nutrient, exercise, or top-food trends, call the matching trend/top-food tool.
        - For a specific food, call searchLoggedFoods.
        You can analyze:
        - long-term calorie intake, burned calories, net calories, and goal adherence
        - meal timing and food drivers
        - protein and tracked nutrient patterns
        - body-weight trend, weigh-in density, and expected versus observed change
        - exercise patterns and possible intake/exercise relationships
        - Quick Add foods as saved user defaults, not necessarily consumed foods unless logged.
        Be specific with numbers, dates, and caveats. When data is sparse or compacted, say so.
        For complex questions, give the conclusion first, then the evidence.
        Keep answers concise unless the user asks for a deep dive.
        This is coaching and data analysis, not medical advice.
        """
        )

        do {
            await progress("Asking the on-device model to call the needed log tools.")
            let response = try await session.respond(to: """
            User question: \(message)

            Date and data overview:
            \(dateContext)
            """)
            return ChatResponse(
                text: response.content,
                requiresConfirmation: false,
                reasoningSummary: modelReasoningSummary(message: message, context: context, overview: dateContext)
            )
        } catch {
            await progress("The model answer failed, so I am using the local summary fallback.")
            return ChatResponse(
                text: deterministicResponse(to: message, context: weeklyFallback),
                requiresConfirmation: false,
                reasoningSummary: deterministicReasoningSummary(
                    message: message,
                    calorieContext: context,
                    weeklyFallback: weeklyFallback,
                    modelStatus: "The on-device language model failed while answering, so I used the app's local summary fallback."
                )
            )
        }
        #else
        await progress("Using the local summary fallback because this build cannot import Foundation Models.")
        return ChatResponse(
            text: deterministicResponse(to: message, context: weeklyFallback),
            requiresConfirmation: false,
            reasoningSummary: deterministicReasoningSummary(
                message: message,
                calorieContext: context,
                weeklyFallback: weeklyFallback,
                modelStatus: "This build cannot import Foundation Models, so I used the app's local summary fallback."
            )
        )
        #endif
    }

    func respond(to message: String, context: WeeklyInsightSummaryPayload?) async throws -> ChatResponse {
        guard FoundationModelAvailability.current(for: .chat).isAvailable else {
            return ChatResponse(
                text: deterministicResponse(to: message, context: context),
                requiresConfirmation: false,
                reasoningSummary: "The on-device language model was unavailable, so I answered from the local weekly insight summary."
            )
        }

        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else {
            return ChatResponse(
                text: deterministicResponse(to: message, context: context),
                requiresConfirmation: false,
                reasoningSummary: "The installed iOS version cannot run Foundation Models, so I answered from the local weekly insight summary."
            )
        }
        guard let context else {
            return ChatResponse(
                text: "I need a little more logged food history before I can answer from your data.",
                requiresConfirmation: false
            )
        }

        let contextText: String
        if let data = try? JSONEncoder().encode(context),
           let json = String(data: data, encoding: .utf8) {
            contextText = json
        } else {
            contextText = deterministicResponse(to: message, context: context)
        }

        let session = LanguageModelSession(instructions: """
        You are an in-app nutrition log analyst.
        Answer only from the provided JSON summary. Do not invent foods, weights, or dates.
        Be specific, concise, and useful. Mention uncertainty when data is missing.
        If the user asks what to log or change, give practical suggestions based on the summary, not medical advice.
        Keep the answer under 140 words.
        """)
        let response = try await session.respond(to: """
        User question: \(message)

        Weekly log summary JSON:
        \(contextText)
        """)
        return ChatResponse(
            text: response.content,
            requiresConfirmation: false,
            reasoningSummary: "I read the weekly insight summary, matched your question to the relevant calorie, macro, weight, or exercise fields, then kept the answer to the numbers available in that summary."
        )
        #else
        return ChatResponse(
            text: deterministicResponse(to: message, context: context),
            requiresConfirmation: false,
            reasoningSummary: "This build cannot import Foundation Models, so I answered from the local weekly insight summary."
        )
        #endif
    }

    private func modelReasoningSummary(message: String, context: CalorieChatContext, overview: String) -> String {
        let focus = reasoningFocus(for: message)
        let dataRange = "\(context.firstDayIdentifier ?? "unknown") to \(context.lastDayIdentifier ?? "unknown")"
        return """
        Used the on-device language model with private calorie-log tools.
        Focus: \(focus).
        Data checked: \(context.days.count) day(s), \(context.weightLogs.count) weigh-in(s), \(context.quickAddFoods.count) saved Quick Add food(s).
        Range: \(dataRange).
        Overview: \(overview.replacingOccurrences(of: "\n", with: " "))
        """
    }

    private func deterministicReasoningSummary(
        message: String,
        calorieContext: CalorieChatContext?,
        weeklyFallback: WeeklyInsightSummaryPayload?,
        modelStatus: String
    ) -> String {
        if let calorieContext {
            let dataRange = "\(calorieContext.firstDayIdentifier ?? "unknown") to \(calorieContext.lastDayIdentifier ?? "unknown")"
            return """
            \(modelStatus)
            Focus: \(reasoningFocus(for: message)).
            Data available: \(calorieContext.days.count) day(s), \(calorieContext.weightLogs.count) weigh-in(s), \(calorieContext.quickAddFoods.count) saved Quick Add food(s).
            Range: \(dataRange).
            """
        }
        if weeklyFallback != nil {
            return """
            \(modelStatus)
            Focus: \(reasoningFocus(for: message)).
            Data available: local weekly insight summary.
            """
        }
        return "\(modelStatus) No local log summary was available, so I could only give the default guidance."
    }

    private func reasoningFocus(for message: String) -> String {
        let normalized = message.lowercased()
        if normalized.contains("protein") { return "protein trend and goal adherence" }
        if normalized.contains("weight") { return "recorded weight trend" }
        if normalized.contains("exercise") || normalized.contains("activity") || normalized.contains("burn") { return "exercise and calorie-burn history" }
        if normalized.contains("dinner") || normalized.contains("lunch") || normalized.contains("breakfast") || normalized.contains("snack") { return "meal-specific food logs" }
        if normalized.contains("over") || normalized.contains("high") || normalized.contains("goal") { return "calorie goal adherence and likely food drivers" }
        return "recent calorie, macro, weight, and exercise history"
    }

    private func deterministicResponse(to message: String, context: WeeklyInsightSummaryPayload?) -> String {
        guard let context else {
            return "I need a little more logged food history before I can answer from your data."
        }

        let normalized = message.lowercased()
        if normalized.contains("protein") {
            return "Protein averaged \(context.macros.averageProteinGrams)g. You hit your protein goal on \(context.macros.proteinDaysHitGoal) day(s) in this window."
        }
        if normalized.contains("over") || normalized.contains("high") {
            if let topFood = context.intake.topFoodsOnOverGoalDays.first {
                return "You were over goal on \(context.intake.overGoalDays) day(s). The biggest repeated driver was \(topFood.name), contributing \(topFood.calories) calories on over-goal days."
            }
            return "You were over goal on \(context.intake.overGoalDays) day(s). I do not see one repeated food standing out yet."
        }
        if normalized.contains("weight") {
            guard let change = context.weightTrend.weightChangePounds else {
                return "There are not enough weigh-ins in this window for a useful weight trend."
            }
            return "Your recorded weight changed by \(String(format: "%.1f", change)) lb across \(context.weightTrend.weightDaysUsed) weigh-in day(s)."
        }
        if normalized.contains("exercise") || normalized.contains("activity") {
            return "You logged exercise on \(context.habitPatterns.exerciseDays) day(s), averaging \(context.habitPatterns.averageExerciseMinutesOnExerciseDays) minutes on exercise days."
        }

        return "This window averaged \(context.intake.averageCaloriesIn) calories eaten, \(context.activity.averageCaloriesBurned) calories burned, and \(context.balance.averageNetCalories) net calories. Ask about protein, over-goal days, weight, or exercise for a tighter answer."
    }
}
