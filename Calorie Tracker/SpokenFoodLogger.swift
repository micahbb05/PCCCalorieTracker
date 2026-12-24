import Foundation

/// Which food someone means, among everything the plus tab has.
struct SpokenFoodMatcher {
    enum Answer {
        case found(CanopyFood)
        /// Probably this one, but not surely enough to log without asking.
        case unsure(CanopyFood)
        /// Several fit about as well.
        case which([CanopyFood])
        case none
    }

    /// Most recent first, which settles ties.
    let foods: [CanopyFood]

    func answer(for query: String) -> Answer {
        let words = Self.words(query)
        guard !words.isEmpty else { return .none }
        let exact = exactMatches(for: query)
        if !exact.isEmpty { return exact.count == 1 ? .found(exact[0]) : .which(Array(exact.prefix(4))) }

        let spoken = FoodResolutionService.normalized(query)
        let ranked = foods.map { (food: $0, score: Self.score(spoken, words, $0.name)) }
            .filter { $0.score >= 0.48 }
            .sorted { $0.score > $1.score }
        guard let best = ranked.first else { return .none }
        let close = ranked.filter { best.score - $0.score <= 0.15 }.map(\.food)
        if close.count > 1 { return .which(Array(close.prefix(4))) }
        // "Rice" is in "Chicken Rice Bowl", but isn't a name for it.
        let namesMost = words.count * 2 >= Self.words(best.food.name).count
        return best.score >= 0.74 && namesMost ? .found(best.food) : .unsure(best.food)
    }

    /// The same words in any order, with or without a plural.
    func exactMatches(for query: String) -> [CanopyFood] {
        let words = Self.words(query)
        return foods.filter { !words.isEmpty && Self.words($0.name) == words }
    }

    private static func score(_ spoken: String, _ words: Set<String>, _ name: String) -> Double {
        let name = FoodResolutionService.normalized(name)
        let shared = Double(words.intersection(Self.words(name)).count) / Double(words.count)
        return shared * 0.48
            + FoodResolutionService.similarity(spoken, name) * 0.30
            + (" \(name) ".contains(" \(spoken) ") ? 0.30 : 0)
    }

    private static func words(_ text: String) -> Set<String> {
        Set(FoodResolutionService.tokens(in: text).map { word in
            word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
        })
    }
}

extension CanopyFood {
    /// A saved recipe that hasn't been eaten yet, so there is no telling how much of it one meal is.
    var isNewRecipe: Bool {
        if case .recipe = origin { !wasEaten } else { false }
    }

    /// For a recipe measured by weight, what was eaten last time.
    private var oneServing: Double? {
        if case .recipe = origin { return isNewRecipe ? nil : usualAmount }
        return servingAmount
    }

    /// This much of the food. Nil when the unit can't be turned into the food's own.
    func portion(amount: Double?, unit: String?) -> CanopyPortion? {
        guard let amount, amount > 0 else {
            // A saved recipe is the whole of it, so one that serves four starts at one serving.
            let isWholeRecipe = isNewRecipe && FoodResolutionService.normalizedUnit(servingUnit) == "serving"
            return CanopyPortion(self, amount: isWholeRecipe ? 1 : nil)
        }
        let own = normalizedRecipeMeasurement(amount: 1, unit: servingUnit)
        guard let unit, !unit.isEmpty else {
            // "2 chicken breasts" is two servings, but "150 chicken" is grams.
            let isSmallUnit = own?.value == 1
            let countsServings = own.map { $0.isWeight || isSmallUnit } == true && !(isSmallUnit && amount >= 10)
            guard countsServings else { return CanopyPortion(self, amount: amount) }
            return oneServing.map { CanopyPortion(self, amount: amount * $0) }
        }
        if FoodResolutionService.normalizedUnit(unit) == FoodResolutionService.normalizedUnit(servingUnit) {
            return CanopyPortion(self, amount: amount)
        }
        if FoodResolutionService.normalizedUnit(unit) == "serving" {
            return oneServing.map { CanopyPortion(self, amount: amount * $0) }
        }
        guard let own, let spoken = normalizedRecipeMeasurement(amount: 1, unit: unit), spoken.isWeight == own.isWeight else { return nil }
        return CanopyPortion(self, amount: amount * spoken.value / own.value)
    }
}

/// Logs food for Siri and Shortcuts, asking only when it isn't clear what was meant.
@MainActor
enum SpokenFoodLogger {
    /// - Returns: What to say.
    static func log(
        _ request: FoodResolutionRequest,
        ask: ([String]) async throws -> String,
        confirm: (String) async throws -> Void
    ) async throws -> String {
        let matcher = SpokenFoodMatcher(foods: try FoodLoggingService().foods())
        let request = amountTaken(from: request, for: matcher)
        func check(_ food: CanopyFood) async throws {
            let calories = food.portion(amount: request.amount, unit: request.unit)?.calories
            try await confirm("Log \(food.name)\(calories.map { ", \($0.formatted()) calories" } ?? "")?")
        }
        let food: CanopyFood
        switch matcher.answer(for: request.query) {
        case let .found(match):
            // All of a new recipe can be several meals.
            if request.amount == nil, match.isNewRecipe, match.servingAmount != 1 { try await check(match) }
            food = match
        case let .unsure(match):
            try await check(match)
            food = match
        case let .which(matches):
            let names = labels(for: matches)
            let choice = try await ask(names)
            guard let index = names.firstIndex(of: choice) else { return review(request.query) }
            food = matches[index]
        case .none:
            return review(request.query)
        }
        return try await log(food, amount: request.amount, unit: request.unit, meal: request.mealGroup)
    }

    static func log(_ food: CanopyFood, amount: Double?, unit: String?, meal: MealGroup?) async throws -> String {
        guard let portion = food.portion(amount: amount, unit: unit) else {
            AddOptionsShortcutRouter.requestPendingFoodReview(food.name)
            return "\(food.name) is measured in \(CanopyUnit(food.servingUnit).label(for: 2)), so I didn't log it. Open Calorie Tracker to choose how much."
        }
        let entry = try FoodLoggingService().log(portion, to: meal)
        let today = await BackgroundWidgetRefreshService.shared.currentSnapshot()
        return "Logged \(entry.name), \(entry.calories.formatted()) calories. \(caloriesLeft(in: today))"
    }

    /// "2 eggs" and "150 grams of rice" say how much, unless that is the food's name.
    static func amountTaken(from request: FoodResolutionRequest, for matcher: SpokenFoodMatcher) -> FoodResolutionRequest {
        var request = request
        request.query = FoodResolutionService.cleanedQuery(request.query)
        guard request.amount == nil, matcher.exactMatches(for: request.query).isEmpty else { return request }
        let parsed = FoodResolutionService.parsedRequest(from: request)
        if parsed.amount != nil { return parsed }
        if let match = request.query.wholeMatch(of: /(\d+(?:\.\d+)?)\s+(?!percent\b|per cent\b)(.+)/.ignoresCase()) {
            request.amount = Double(match.1)
            request.query = String(match.2)
        }
        return request
    }

    /// Each name once. Two foods with the same name are told apart by their calories.
    static func labels(for foods: [CanopyFood]) -> [String] {
        let counts = Dictionary(grouping: foods) { $0.name.lowercased() }.mapValues(\.count)
        var used = Set<String>()
        return foods.map { food in
            var label = food.name
            if counts[food.name.lowercased()] ?? 0 > 1 { label += ", \(CanopyPortion(food).calories.formatted()) calories" }
            if used.contains(label) { label += food.source.map { " (\($0.lowercased()))" } ?? " (saved)" }
            used.insert(label)
            return label
        }
    }

    private static func review(_ query: String) -> String {
        AddOptionsShortcutRouter.requestPendingFoodReview(query)
        return "I couldn't find \(query) in your foods. Open Calorie Tracker to search for it."
    }

    // MARK: - What is left

    static func caloriesLeft(in today: WidgetCalorieSnapshot) -> String {
        let left = today.goalCalories - today.consumedCalories
        return left >= 0 ? "You have \(left.formatted()) left." : "You're \((-left).formatted()) over your goal."
    }

    static func left(in today: WidgetCalorieSnapshot) -> String {
        let calories = today.goalCalories - today.consumedCalories
        let protein = today.trackedNutrients.first { $0.key == "g_protein" }.map { $0.goal - $0.total }
        if calories >= 0 {
            guard let protein else { return "You have \(calories.formatted()) calories left today." }
            return protein > 0
                ? "You have \(calories.formatted()) calories and \(protein.formatted()) grams of protein left today."
                : "You have \(calories.formatted()) calories left today, and you've reached your protein goal."
        }
        let over = "You're \((-calories).formatted()) calories over your goal today"
        guard let protein, protein > 0 else { return over + "." }
        return over + ", with \(protein.formatted()) grams of protein to go."
    }
}
