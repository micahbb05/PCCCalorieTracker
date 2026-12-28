// Calorie Tracker 2026

import AppIntents
import Foundation
import HealthKit

enum MealGroupAppEnum: String, AppEnum {
    case automatic
    case breakfast
    case lunch
    case dinner
    case snack

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Meal")
    static var caseDisplayRepresentations: [MealGroupAppEnum: DisplayRepresentation] = [
        .automatic: "Automatic",
        .breakfast: "Breakfast",
        .lunch: "Lunch",
        .dinner: "Dinner",
        .snack: "Snack"
    ]

    var mealGroup: MealGroup? {
        switch self {
        case .automatic: return nil
        case .breakfast: return .breakfast
        case .lunch: return .lunch
        case .dinner: return .dinner
        case .snack: return .snack
        }
    }
}

enum FoodServingUnitAppEnum: String, AppEnum {
    case automatic
    case gram
    case ounce
    case serving
    case cup
    case tablespoon
    case teaspoon

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Serving Unit")
    static var caseDisplayRepresentations: [FoodServingUnitAppEnum: DisplayRepresentation] = [
        .automatic: "Automatic",
        .gram: "Grams",
        .ounce: "Ounces",
        .serving: "Servings",
        .cup: "Cups",
        .tablespoon: "Tablespoons",
        .teaspoon: "Teaspoons"
    ]

    var storageValue: String? {
        switch self {
        case .automatic: return nil
        case .gram: return "g"
        case .ounce: return "oz"
        case .serving: return "serving"
        case .cup: return "cup"
        case .tablespoon: return "tbsp"
        case .teaspoon: return "tsp"
        }
    }
}

enum ExerciseTypeAppEnum: String, AppEnum {
    case weightLifting
    case running
    case cycling
    case custom

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Exercise Type")
    static var caseDisplayRepresentations: [ExerciseTypeAppEnum: DisplayRepresentation] = [
        .weightLifting: "Weight Lifting",
        .running: "Running",
        .cycling: "Cycling",
        .custom: "Custom"
    ]

    var exerciseType: ExerciseType {
        switch self {
        case .weightLifting: return .weightLifting
        case .running: return .running
        case .cycling: return .cycling
        case .custom: return .directCalories
        }
    }
}

enum AppDestinationEnum: String, AppEnum {
    case addFood
    case today
    case quickAdd
    case recipes
    case history
    case goals

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Destination")
    static var caseDisplayRepresentations: [AppDestinationEnum: DisplayRepresentation] = [
        .addFood: "Add Food",
        .today: "Today",
        .quickAdd: "Quick Add",
        .recipes: "Recipes",
        .history: "History",
        .goals: "Goals"
    ]
}

enum CalorieLogRangeAppEnum: String, AppEnum {
    case sevenDays
    case fourteenDays
    case thirtyDays
    case ninetyDays
    case all

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Range")
    static var caseDisplayRepresentations: [CalorieLogRangeAppEnum: DisplayRepresentation] = [
        .sevenDays: "Last 7 Days",
        .fourteenDays: "Last 14 Days",
        .thirtyDays: "Last 30 Days",
        .ninetyDays: "Last 90 Days",
        .all: "All History"
    ]

    var recentDays: Int? {
        switch self {
        case .sevenDays: return 7
        case .fourteenDays: return 14
        case .thirtyDays: return 30
        case .ninetyDays: return 90
        case .all: return nil
        }
    }
}

struct QuickAddFoodEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Quick Add Food")
    static var defaultQuery = QuickAddFoodEntityQuery()

    let id: UUID
    let name: String
    let requestedAmount: Double?
    let requestedUnit: String?

    init(id: UUID, name: String, requestedAmount: Double? = nil, requestedUnit: String? = nil) {
        self.id = id
        self.name = name
        self.requestedAmount = requestedAmount
        self.requestedUnit = requestedUnit
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct QuickAddFoodEntityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [QuickAddFoodEntity] {
        let foods = FoodLoggingService().loadQuickAddFoods()
        return foods
            .filter { identifiers.contains($0.id) }
            .map { QuickAddFoodEntity(id: $0.id, name: $0.name) }
    }

    func entities(matching string: String) async throws -> [QuickAddFoodEntity] {
        let foods = FoodLoggingService().loadQuickAddFoods()
        let parsed = FoodResolutionService.parsedRequest(from: FoodResolutionRequest(query: string))
        let ranked = await FoodResolutionService().resolve(
            request: parsed,
            quickAddFoods: foods
        )

        if let ranked {
            return [
                QuickAddFoodEntity(
                    id: ranked.candidate.food.id,
                    name: ranked.candidate.food.name,
                    requestedAmount: ranked.requestedAmount,
                    requestedUnit: ranked.requestedUnit
                )
            ]
        }

        let normalizedQuery = FoodResolutionService.normalized(parsed.query)
        return foods
            .filter { FoodResolutionService.normalized($0.name).contains(normalizedQuery) }
            .prefix(8)
            .map {
                QuickAddFoodEntity(
                    id: $0.id,
                    name: $0.name,
                    requestedAmount: parsed.amount,
                    requestedUnit: parsed.unit
                )
            }
    }

    func suggestedEntities() async throws -> [QuickAddFoodEntity] {
        FoodLoggingService()
            .loadQuickAddFoods()
            .sorted { $0.lastUsedAt > $1.lastUsedAt }
            .prefix(12)
            .map { QuickAddFoodEntity(id: $0.id, name: $0.name) }
    }
}

struct SpokenFoodLogEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Food")
    static var defaultQuery = SpokenFoodLogEntityQuery()

    let id: String
    let spokenText: String

    init(spokenText: String) {
        let trimmed = spokenText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.spokenText = trimmed
        self.id = trimmed.data(using: .utf8)?.base64EncodedString() ?? trimmed
    }

    init(id: String) {
        self.id = id
        if let data = Data(base64Encoded: id),
           let decoded = String(data: data, encoding: .utf8) {
            self.spokenText = decoded
        } else {
            self.spokenText = id
        }
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(spokenText)")
    }
}

struct SpokenFoodLogEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SpokenFoodLogEntity] {
        identifiers.map(SpokenFoodLogEntity.init(id:))
    }

    func entities(matching string: String) async throws -> [SpokenFoodLogEntity] {
        let cleaned = FoodResolutionService.cleanedQuery(string)
        guard !cleaned.isEmpty else { return [] }
        return [SpokenFoodLogEntity(spokenText: cleaned)]
    }

    func suggestedEntities() async throws -> [SpokenFoodLogEntity] {
        try await QuickAddFoodEntityQuery()
            .suggestedEntities()
            .map { SpokenFoodLogEntity(spokenText: $0.name) }
    }
}

struct OpenAddOptionsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Add Flow"
    static var description = IntentDescription("Opens Calorie Tracker to the manual add flow.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AddOptionsShortcutRouter.requestOpenAddOptions()
        return .result()
    }
}

struct OpenCalorieTrackerDestinationIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Calorie Tracker"
    static var description = IntentDescription("Opens Calorie Tracker to a useful destination.")
    static var openAppWhenRun = true

    @Parameter(title: "Destination", default: .today)
    var destination: AppDestinationEnum

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AddOptionsShortcutRouter.requestOpen(destination)
        return .result(dialog: "Opening \(destination.rawValue).")
    }
}

struct LogFoodIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Food"
    static var description = IntentDescription("Logs a saved food, a recipe or something you've eaten before.")
    static var openAppWhenRun = false
    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$foodDescription)")
    }

    @Parameter(title: "Food", requestValueDialog: "What did you eat?")
    var foodDescription: String

    @Parameter(title: "Amount", requestValueDialog: "How much did you have?")
    var amount: Double?

    @Parameter(title: "Unit", default: .automatic)
    var unit: FoodServingUnitAppEnum

    @Parameter(title: "Meal", default: .automatic)
    var meal: MealGroupAppEnum

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let request = FoodResolutionRequest(
            query: foodDescription, amount: amount, unit: unit.storageValue, mealGroup: meal.mealGroup
        )
        let reply = try await SpokenFoodLogger.log(request) { names in
            try await $foodDescription.requestDisambiguation(among: names, dialog: "Which one?")
        } confirm: { question in
            try await requestConfirmation(actionName: .log, dialog: IntentDialog(stringLiteral: question))
        }
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

struct LogSpokenFoodIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Spoken Food"
    static var description = IntentDescription("Logs a saved food, a recipe or something you've eaten before.")
    static var openAppWhenRun = false
    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$food)")
    }

    @Parameter(title: "Food")
    var food: SpokenFoodLogEntity

    @Parameter(title: "Meal", default: .automatic)
    var meal: MealGroupAppEnum

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let request = FoodResolutionRequest(query: food.spokenText, mealGroup: meal.mealGroup)
        let reply = try await SpokenFoodLogger.log(request) { names in
            try await $food.requestDisambiguation(
                among: names.map { SpokenFoodLogEntity(spokenText: $0) }, dialog: "Which one?"
            ).spokenText
        } confirm: { question in
            try await requestConfirmation(actionName: .log, dialog: IntentDialog(stringLiteral: question))
        }
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

struct LogQuickAddFoodIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Quick Add Food"
    static var description = IntentDescription("Logs a selected saved Quick Add food.")
    static var openAppWhenRun = false

    @Parameter(title: "Food")
    var food: QuickAddFoodEntity

    @Parameter(title: "Amount")
    var amount: Double?

    @Parameter(title: "Unit", default: .automatic)
    var unit: FoodServingUnitAppEnum

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let match = try FoodLoggingService().foods().first {
            if case .saved(food.id) = $0.origin { true } else { false }
        }
        guard let match else { return .result(dialog: "I could not find that Quick Add food.") }
        let reply = try await SpokenFoodLogger.log(
            match, amount: amount ?? food.requestedAmount, unit: unit.storageValue ?? food.requestedUnit, meal: nil
        )
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

struct LogExerciseIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Exercise"
    static var description = IntentDescription("Logs exercise calories.")
    static var openAppWhenRun = false

    @Parameter(title: "Exercise", default: .custom)
    var exercise: ExerciseTypeAppEnum

    @Parameter(title: "Calories")
    var calories: Int

    @Parameter(title: "Minutes")
    var minutes: Int?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard AppDeviceIdentity.isPrimary() else {
            return .result(dialog: "That wasn't logged. Add exercise on your primary device.")
        }
        let entry = ExerciseEntry(
            id: UUID(),
            exerciseType: exercise.exerciseType,
            durationMinutes: max(minutes ?? 0, 0),
            calories: max(calories, 0),
            createdAt: Date()
        )
        try ExerciseIntentStore().append(entry)
        return .result(dialog: "Logged \(entry.calories) exercise calories.")
    }
}

struct AskTodayStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask Today's Status"
    static var description = IntentDescription("Summarizes today's logged calories.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = FoodLoggingService()
        let entries = store.todayEntries()
        let calories = entries.reduce(0) { $0 + $1.calories }
        let protein = entries.reduce(0) { $0 + $1.protein }
        return .result(dialog: "You have logged \(calories) calories and \(protein) grams of protein today.")
    }
}

struct AskCaloriesLeftIntent: AppIntent {
    static var title: LocalizedStringResource = "Calories Left"
    static var description = IntentDescription("Answers how many calories and how much protein you have left today.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let today = await BackgroundWidgetRefreshService.shared.currentSnapshot()
        return .result(dialog: IntentDialog(stringLiteral: SpokenFoodLogger.left(in: today)))
    }
}

struct LogWeightIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Weight"
    static var description = IntentDescription("Saves your weight in pounds to the Health app.")
    static var openAppWhenRun = false

    @Parameter(title: "Pounds", requestValueDialog: "What do you weigh?")
    var pounds: Double

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let weight = (pounds * 10).rounded() / 10
        let text = weight.formatted(.number.precision(.fractionLength(0...1)))
        guard HealthKitService.weightRange.contains(weight) else {
            return .result(dialog: "\(text) pounds doesn't look right, so I didn't log it.")
        }
        // A misheard number is usually far from the last weigh-in.
        let saved = UserDefaults.standard.string(forKey: "healthWeighInsData") ?? ""
        let weighIns = (try? JSONDecoder().decode([HealthWeighInDay].self, from: Data(saved.utf8))) ?? []
        if let last = weighIns.max(by: { $0.dayIdentifier < $1.dayIdentifier })?.representativePounds,
           abs(weight - last) > last * 0.08 {
            try await requestConfirmation(actionName: .log, dialog: "Did you say \(text) pounds?")
        }
        do {
            try await HealthKitService.save(
                pounds: weight, at: Date(), in: HKHealthStore(), readTypes: HealthKitService.readTypes
            )
        } catch let error as HealthKitService.WeightError {
            return .result(dialog: IntentDialog(stringLiteral: error.errorDescription ?? "That wasn't logged."))
        } catch {
            return .result(dialog: "That wasn't logged. Open Calorie Tracker and log it there.")
        }
        return .result(dialog: "Logged \(text) pounds.")
    }
}

struct AskWeeklyInsightIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask Weekly Insight"
    static var description = IntentDescription("Opens Calorie Tracker to review weekly insights.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AddOptionsShortcutRouter.requestOpen(.history)
        return .result(dialog: "Opening weekly insights.")
    }
}

struct AskDinnerYesterdayIntent: AppIntent {
    static var title: LocalizedStringResource = "Dinner Yesterday"
    static var description = IntentDescription("Answers what you logged for dinner yesterday.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let engine = CalorieLogIntentSupport.makeEngine() else {
            return .result(dialog: "I do not have enough Calorie Tracker history to answer yet.")
        }
        return .result(dialog: IntentDialog(stringLiteral: engine.mealLogs(day: "yesterday", mealGroup: "dinner").siriPlainText))
    }
}

struct AskProteinTodayIntent: AppIntent {
    static var title: LocalizedStringResource = "Protein Today"
    static var description = IntentDescription("Answers how much protein you have logged today.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let engine = CalorieLogIntentSupport.makeEngine() else {
            return .result(dialog: "I do not have enough Calorie Tracker history to answer yet.")
        }
        return .result(dialog: IntentDialog(stringLiteral: engine.nutrientTrend(nutrientKey: "g_protein", startDay: "today", endDay: "today", recentDays: nil).siriPlainText))
    }
}

struct AskWeightTrendIntent: AppIntent {
    static var title: LocalizedStringResource = "Weight Trend"
    static var description = IntentDescription("Answers how your weight is trending.")
    static var openAppWhenRun = false

    @Parameter(title: "Range", default: .thirtyDays)
    var range: CalorieLogRangeAppEnum

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let engine = CalorieLogIntentSupport.makeEngine() else {
            return .result(dialog: "I do not have enough Calorie Tracker history to answer yet.")
        }
        return .result(dialog: IntentDialog(stringLiteral: engine.weightTrend(startDay: nil, endDay: nil, recentDays: range.recentDays).siriPlainText))
    }
}

struct AskCalorieWeekStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Calorie Week Status"
    static var description = IntentDescription("Answers whether you were over calories recently.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let engine = CalorieLogIntentSupport.makeEngine() else {
            return .result(dialog: "I do not have enough Calorie Tracker history to answer yet.")
        }
        return .result(dialog: IntentDialog(stringLiteral: engine.calorieTrend(startDay: nil, endDay: nil, recentDays: 7).siriPlainText))
    }
}

struct AskTopFoodsIntent: AppIntent {
    static var title: LocalizedStringResource = "Top Foods"
    static var description = IntentDescription("Answers which logged foods contributed the most calories.")
    static var openAppWhenRun = false

    @Parameter(title: "Range", default: .sevenDays)
    var range: CalorieLogRangeAppEnum

    @Parameter(title: "Meal", default: .automatic)
    var meal: MealGroupAppEnum

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let engine = CalorieLogIntentSupport.makeEngine() else {
            return .result(dialog: "I do not have enough Calorie Tracker history to answer yet.")
        }
        return .result(dialog: IntentDialog(stringLiteral: engine.topFoods(
            startDay: nil,
            endDay: nil,
            recentDays: range.recentDays,
            mealGroup: meal.mealGroup?.rawValue,
            limit: 5
        ).siriPlainText))
    }
}

struct ImportRecipeIntent: AppIntent {
    static var title: LocalizedStringResource = "Import Recipe"
    static var description = IntentDescription("Starts a recipe import from text.")
    static var openAppWhenRun = true

    @Parameter(title: "Recipe Text")
    var recipeText: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AddOptionsShortcutRouter.requestPendingRecipeImport(recipeText)
        return .result(dialog: "Opening Calorie Tracker to review the recipe.")
    }
}

struct CalorieTrackerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogFoodIntent(),
            phrases: [
                "Log food in \(.applicationName)",
                "Add food in \(.applicationName)"
            ],
            shortTitle: "Log Food",
            systemImageName: "fork.knife.circle"
        )

        AppShortcut(
            intent: AskTodayStatusIntent(),
            phrases: [
                "How many calories have I logged in \(.applicationName)",
                "Check today in \(.applicationName)"
            ],
            shortTitle: "Today",
            systemImageName: "flame"
        )

        AppShortcut(
            intent: AskCaloriesLeftIntent(),
            phrases: [
                "How many calories do I have left in \(.applicationName)",
                "How many calories are left in \(.applicationName)",
                "What do I have left today in \(.applicationName)"
            ],
            shortTitle: "Calories Left",
            systemImageName: "gauge.with.needle"
        )

        AppShortcut(
            intent: LogWeightIntent(),
            phrases: [
                "Log my weight in \(.applicationName)",
                "Record my weight in \(.applicationName)"
            ],
            shortTitle: "Log Weight",
            systemImageName: "scalemass.fill"
        )

        AppShortcut(
            intent: AskDinnerYesterdayIntent(),
            phrases: [
                "What did I have for dinner yesterday in \(.applicationName)",
                "What was dinner yesterday in \(.applicationName)"
            ],
            shortTitle: "Dinner Yesterday",
            systemImageName: "fork.knife"
        )

        AppShortcut(
            intent: AskProteinTodayIntent(),
            phrases: [
                "How much protein have I had today in \(.applicationName)",
                "Check protein today in \(.applicationName)"
            ],
            shortTitle: "Protein Today",
            systemImageName: "chart.bar"
        )

        AppShortcut(
            intent: AskWeightTrendIntent(),
            phrases: [
                "How is my weight trending in \(.applicationName)",
                "Check my weight trend in \(.applicationName)"
            ],
            shortTitle: "Weight Trend",
            systemImageName: "scalemass"
        )

        AppShortcut(
            intent: AskCalorieWeekStatusIntent(),
            phrases: [
                "Was I over calories this week in \(.applicationName)",
                "Check calories this week in \(.applicationName)"
            ],
            shortTitle: "Calories Week",
            systemImageName: "calendar"
        )

        AppShortcut(
            intent: LogExerciseIntent(),
            phrases: [
                "Log exercise in \(.applicationName)",
                "Add exercise calories in \(.applicationName)"
            ],
            shortTitle: "Log Exercise",
            systemImageName: "figure.run"
        )

        AppShortcut(
            intent: OpenAddOptionsIntent(),
            phrases: [
                "Open add options in \(.applicationName)",
                "Open manual add in \(.applicationName)",
                "Open the add flow in \(.applicationName)"
            ],
            shortTitle: "Add Flow",
            systemImageName: "plus.circle"
        )
    }
}

enum CalorieLogIntentSupport {
    static func makeEngine() -> CalorieLogQueryEngine? {
        CalorieChatContextProvider().makeContext().map(CalorieLogQueryEngine.init(context:))
    }
}

private extension String {
    var siriPlainText: String {
        self
            .replacingOccurrences(of: #"(?m)^#{1,6}\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^\s*[-*]\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "\n", with: ". ")
            .replacingOccurrences(of: #"[\t ]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum AddOptionsShortcutRouter {
    static let requestNotificationName = Notification.Name("CalorieTrackerOpenAddOptionsShortcut")
    static let destinationNotificationName = Notification.Name("CalorieTrackerOpenDestinationShortcut")
    private static let pendingOpenAddOptionsKey = "pendingOpenAddOptionsShortcut"
    private static let pendingDestinationKey = "pendingShortcutDestination"
    private static let pendingFoodReviewKey = "pendingShortcutFoodReview"
    private static let pendingFoodReviewDateKey = "pendingShortcutFoodReviewDate"
    private static let pendingRecipeImportKey = "pendingShortcutRecipeImport"
    private static let pendingMealKey = "pendingReminderMeal"
    private static let pendingMealDayKey = "pendingReminderMealDay"

    @MainActor
    static func requestOpenAddOptions(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: pendingOpenAddOptionsKey)
        NotificationCenter.default.post(name: requestNotificationName, object: nil)
    }

    @MainActor
    static func requestOpen(_ destination: AppDestinationEnum, defaults: UserDefaults = .standard) {
        defaults.set(destination.rawValue, forKey: pendingDestinationKey)
        if destination == .addFood {
            requestOpenAddOptions(defaults: defaults)
        } else {
            NotificationCenter.default.post(name: destinationNotificationName, object: nil)
        }
    }

    /// Opens the add screen on the meal a reminder was about.
    @MainActor
    static func requestAdd(to meal: MealGroup, on day: String, defaults: UserDefaults = .standard) {
        defaults.set(meal.rawValue, forKey: pendingMealKey)
        defaults.set(day, forKey: pendingMealDayKey)
        requestOpenAddOptions(defaults: defaults)
    }

    /// Nil once the reminder's day is over: food is logged to today, where that meal may not have come yet.
    static func consumePendingMeal(today: String, defaults: UserDefaults = .standard) -> MealGroup? {
        guard let meal = defaults.string(forKey: pendingMealKey).flatMap(MealGroup.init(rawValue:)) else { return nil }
        let day = defaults.string(forKey: pendingMealDayKey)
        defaults.removeObject(forKey: pendingMealKey)
        defaults.removeObject(forKey: pendingMealDayKey)
        return day == today ? meal : nil
    }

    /// Food Siri couldn't match, to search for when the app next opens.
    static func requestPendingFoodReview(_ text: String, at date: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(text, forKey: pendingFoodReviewKey)
        defaults.set(date, forKey: pendingFoodReviewDateKey)
    }

    @MainActor
    static func requestPendingRecipeImport(_ text: String, defaults: UserDefaults = .standard) {
        defaults.set(text, forKey: pendingRecipeImportKey)
        NotificationCenter.default.post(name: destinationNotificationName, object: nil)
    }

    /// Only on the day it was asked for: later, logging it would put it on the wrong day.
    static func consumePendingFoodReview(at date: Date = Date(), defaults: UserDefaults = .standard) -> String? {
        guard let text = defaults.string(forKey: pendingFoodReviewKey) else { return nil }
        let asked = defaults.object(forKey: pendingFoodReviewDateKey) as? Date
        defaults.removeObject(forKey: pendingFoodReviewKey)
        defaults.removeObject(forKey: pendingFoodReviewDateKey)
        guard let asked, Calendar.autoupdatingCurrent.isDate(asked, inSameDayAs: date) else { return nil }
        return text
    }

    static func consumePendingRecipeImport(defaults: UserDefaults = .standard) -> String? {
        guard let text = defaults.string(forKey: pendingRecipeImportKey) else { return nil }
        defaults.removeObject(forKey: pendingRecipeImportKey)
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    @MainActor
    static func consumePendingOpenAddOptions(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.bool(forKey: pendingOpenAddOptionsKey) else { return false }
        defaults.set(false, forKey: pendingOpenAddOptionsKey)
        return true
    }

    static func consumePendingDestination(defaults: UserDefaults = .standard) -> AppDestinationEnum? {
        guard let raw = defaults.string(forKey: pendingDestinationKey),
              let destination = AppDestinationEnum(rawValue: raw)
        else { return nil }
        defaults.removeObject(forKey: pendingDestinationKey)
        return destination
    }
}

struct ExerciseIntentStore {
    private let defaults: UserDefaults
    private var calendar: Calendar

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var centralCalendar = Calendar(identifier: .gregorian)
        centralCalendar.timeZone = TimeZone.autoupdatingCurrent
        self.calendar = centralCalendar
    }

    func append(_ entry: ExerciseEntry) throws {
        let raw = defaults.string(forKey: DayArchive.exerciseKey) ?? ""
        let reading = DayArchive.read(raw, as: ExerciseEntry.self)
        guard raw.isEmpty || reading?.isDamaged == false else { throw ShortcutLogError.unreadableHistory }
        var archive = reading?.days ?? [:]
        archive[dayIdentifier(for: entry.createdAt), default: []].append(entry)
        saveArchive(archive)
        ShortcutLogSignal.send(defaults: defaults)
    }

    private func saveArchive(_ archive: [String: [ExerciseEntry]]) {
        guard let json = StableJSON.string(archive) else { return }
        defaults.set(json, forKey: "dailyExerciseArchiveData")
    }

    private func dayIdentifier(for date: Date) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}
