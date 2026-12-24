import SwiftUI

/// A food that can be logged, wherever it came from. Calories and nutrients are for `servingAmount`.
struct CanopyFood: Identifiable {
    enum Origin {
        case saved(UUID)
        case recipe(Recipe)
        case logged(Recipe?)
        case packaged
        case estimate
    }

    var id: String = UUID().uuidString
    var name: String
    /// Brand, or where the food is kept.
    var source: String?
    var calories: Double
    var nutrients: [String: Double]
    var servingAmount: Double
    var servingUnit: String
    /// The amount offered first: what was eaten last time, or the serving itself.
    var usualAmount: Double
    /// Other amounts logged lately, newest first.
    var recentAmounts: [Double] = []
    /// The usual amount is the one typed in search.
    var hasTypedAmount = false
    /// Nutrients AI worked out because the food didn't list them.
    var estimatedNutrients: [String]?
    var origin: Origin
    /// The name as search compares it, worked out once because the log can hold thousands of foods.
    let searchName: String
    let searchWords: [Substring]
    /// The words of the name alone, ready to compare with a misspelled one.
    let nameWords: [CanopySearchWord]

    init(
        id: String = UUID().uuidString,
        name: String,
        source: String? = nil,
        calories: Int,
        nutrients: [String: Int],
        servingAmount: Double?,
        servingUnit: String?,
        usualAmount: Double? = nil,
        origin: Origin
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.calories = Double(calories)
        self.nutrients = nutrients.mapValues(Double.init)
        let amount = max(servingAmount ?? 1, 0.01)
        self.servingAmount = amount
        let unit = (servingUnit ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.servingUnit = unit.isEmpty ? "serving" : unit
        self.usualAmount = usualAmount ?? amount
        self.origin = origin
        searchName = CanopyFoodLibrary.normalized(name)
        searchWords = (searchName + " " + CanopyFoodLibrary.normalized(source ?? "")).split(separator: " ")
        nameWords = searchName.split(separator: " ").map { CanopySearchWord($0) }
    }

    /// A food as it was logged, in the amount it was logged.
    init(_ entry: MealEntry, id: String = UUID().uuidString) {
        self.init(
            id: id,
            name: entry.name,
            calories: entry.calories,
            nutrients: entry.nutrientValues,
            servingAmount: entry.loggedRecipe?.servingAmount ?? entry.servingAmount,
            servingUnit: entry.loggedRecipe?.servingUnit ?? entry.servingUnit,
            origin: .logged(entry.loggedRecipe)
        )
        if let exact = entry.exactNutrition {
            calories = exact.calories
            nutrients.merge(exact.nutrients) { $1 }
        }
        estimatedNutrients = entry.estimatedNutrients
    }

    /// A saved recipe, all of it.
    init(_ recipe: Recipe) {
        self.init(
            id: "recipe-\(recipe.id)",
            name: recipe.name,
            source: "Recipe",
            calories: recipe.totalCalories,
            nutrients: recipe.totalNutrients,
            servingAmount: recipe.servingAmount,
            servingUnit: recipe.servingUnit,
            origin: .recipe(recipe)
        )
    }

    /// An ingredient, in the amount its recipe uses.
    init(_ ingredient: RecipeIngredient) {
        self.init(
            name: ingredient.name,
            calories: ingredient.baseCalories,
            nutrients: ingredient.baseNutrients,
            servingAmount: ingredient.baseServingAmount,
            servingUnit: ingredient.servingUnit,
            usualAmount: ingredient.logMultiplier > 0 ? ingredient.loggedServingAmount : nil,
            origin: ingredient.sourceQuickAddID.map { .saved($0) } ?? .estimate
        )
        estimatedNutrients = ingredient.estimatedNutrients
    }

    /// Nil unless this is a recipe, saved or logged before.
    var recipe: Recipe? {
        switch origin {
        case let .recipe(recipe): recipe
        case let .logged(recipe): recipe
        default: nil
        }
    }
}

/// A food together with how much of it.
struct CanopyPortion: Identifiable {
    var food: CanopyFood
    var amount: Double

    init(_ food: CanopyFood, amount: Double? = nil) {
        self.food = food
        self.amount = amount ?? food.usualAmount
    }

    var id: String { food.id }
    var scale: Double { amount / food.servingAmount }
    var calories: Int { Int((food.calories * scale).rounded()) }
    var nutrients: [String: Int] { food.nutrients.mapValues { Int(($0 * scale).rounded()) } }

    /// What rounding took off, to keep with a log entry.
    var exactNutrition: ExactNutrition? {
        ExactNutrition(
            calories: food.calories * scale,
            nutrients: food.nutrients.mapValues { $0 * scale },
            roundedCalories: calories,
            roundedNutrients: nutrients
        )
    }

    var isOneServing: Bool { abs(amount - food.servingAmount) < 0.001 }

    var draftItem: AIJobDraft.Item {
        AIJobDraft.Item(name: food.name, amount: amount, unit: food.servingUnit, calories: calories, nutrients: nutrients)
    }

    /// Corrects the serving the calories and nutrients are for, leaving those numbers alone.
    /// The amount eaten moves with it only when it is meant to stay one serving.
    mutating func setServingSize(_ size: Double, keepingOneServing: Bool) {
        food.servingAmount = max(size, 0.01)
        if keepingOneServing { amount = food.servingAmount }
    }

    /// The recipe with every ingredient scaled to this amount, so it can still be edited after logging.
    var recipe: Recipe? { food.recipe?.scaled(by: scale) }
}

extension Recipe {
    /// The foods picked to log, in the amounts picked. A recipe among them adds its own ingredients.
    init(name: String, portions: [CanopyPortion]) {
        self.init(name: name.trimmingCharacters(in: .whitespacesAndNewlines), ingredients: portions.flatMap { portion in
            portion.recipe?.ingredients.map { $0.withNewID() } ?? [RecipeIngredient(portion)]
        })
        useAutomaticServing()
    }

    /// A separate recipe with the same ingredients, named so the two can be told apart.
    func duplicated(besides recipes: [Recipe]) -> Recipe {
        let names = Set(recipes.map { $0.name.lowercased() })
        var copyName = "\(name) copy", number = 2
        while names.contains(copyName.lowercased()) {
            copyName = "\(name) copy \(number)"
            number += 1
        }
        return Recipe(name: copyName, ingredients: ingredients.map { $0.withNewID() }, servingAmount: servingAmount, servingUnit: servingUnit)
    }

    func scaled(by scale: Double) -> Recipe {
        var copy = self
        copy.servingAmount = max(servingAmount * scale, 0.01)
        copy.ingredients = ingredients.map { ingredient in
            var ingredient = ingredient
            ingredient.logMultiplier *= scale
            return ingredient
        }
        return copy
    }

    /// Whether this is some amount of `other`, with nothing else different.
    func isPortion(of other: Recipe) -> Bool {
        guard id == other.id, let scale = scale(of: other) else { return false }
        return Self.hasSameIngredients(ingredients, other.scaled(by: scale).ingredients)
    }

    /// How much of `other` this is, by the first ingredient that has any amount.
    private func scale(of other: Recipe) -> Double? {
        guard ingredients.count == other.ingredients.count else { return nil }
        for (mine, theirs) in zip(ingredients, other.ingredients) where theirs.loggedServingAmount > 0 {
            let scale = mine.loggedServingAmount / theirs.loggedServingAmount
            return scale > 0 ? scale : nil
        }
        return nil
    }

    private static func hasSameIngredients(_ a: [RecipeIngredient], _ b: [RecipeIngredient]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { isSame($0, $1) }
    }

    private static func isSame(_ a: RecipeIngredient, _ b: RecipeIngredient) -> Bool {
        a.id == b.id && a.name == b.name && a.servingUnit == b.servingUnit && a.baseCalories == b.baseCalories
            && a.baseNutrients == b.baseNutrients && abs(a.baseServingAmount - b.baseServingAmount) < 0.0001
            && abs(a.loggedServingAmount - b.loggedServingAmount) <= max(b.loggedServingAmount * 0.0005, 0.0001)
    }

    /// This saved recipe with the ingredient changes made while logging some of it.
    /// - Parameters:
    ///   - opened: What was opened to log, a portion of this recipe.
    ///   - changed: The same after the changes.
    ///   - portion: How much the amount was changed after opening. That alone isn't a change to the recipe.
    /// - Returns: Nil when no ingredient was changed.
    func withChanges(from opened: Recipe, to changed: Recipe, portion: Double) -> Recipe? {
        guard portion > 0, !changed.ingredients.isEmpty, let openedScale = opened.scale(of: self),
              !Self.hasSameIngredients(changed.ingredients, opened.scaled(by: portion).ingredients) else { return nil }
        let before = Dictionary(ingredients.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var copy = self
        copy.ingredients = changed.ingredients.map { ingredient in
            var full = ingredient
            full.logMultiplier /= openedScale * portion
            // What wasn't touched stays exactly as saved.
            if let old = before[full.id], Self.isSame(full, old) { return old }
            let amount = (full.loggedServingAmount * 100).rounded() / 100
            if full.loggedServingAmount > 0, amount > 0 { full.logMultiplier = amount / full.baseServingAmount }
            return full
        }
        if hasAutomaticServing { copy.useAutomaticServing() }
        return copy
    }

    /// Puts another food in an ingredient's place, keeping its position.
    mutating func swapIngredient(_ id: UUID, for portion: CanopyPortion) {
        guard let index = ingredients.firstIndex(where: { $0.id == id }) else { return }
        ingredients[index] = RecipeIngredient(portion, id: id)
    }

    /// Grams in the whole recipe, when every ingredient is weighed.
    var ingredientWeight: Double? {
        guard !ingredients.isEmpty else { return nil }
        var total = 0.0
        for ingredient in ingredients where ingredient.loggedServingAmount > 0 {
            guard let measured = normalizedRecipeMeasurement(amount: ingredient.loggedServingAmount, unit: ingredient.servingUnit),
                  measured.isWeight else { return nil }
            total += measured.value
        }
        return total
    }

    /// Whether what it makes is what would be worked out for it: its weight in grams, or one serving without one.
    var hasAutomaticServing: Bool {
        guard let weight = ingredientWeight else { return servingAmount == 1 && servingUnit.lowercased() == "serving" }
        guard let unit = normalizedRecipeMeasurement(amount: 1, unit: servingUnit), unit.isWeight, unit.value == 1 else { return false }
        // Amounts are rounded to whole grams, and to 1 g at the least.
        return abs(servingAmount - weight) <= 0.51 || (weight < 1 && servingAmount == 1)
    }

    mutating func useAutomaticServing() {
        guard !hasAutomaticServing else { return }
        if let weight = ingredientWeight {
            (servingAmount, servingUnit) = (max(weight.rounded(), 1), "g")
        } else {
            (servingAmount, servingUnit) = (1, "serving")
        }
    }

    /// Changes the unit it's measured in, keeping the amount true: 567 g becomes 20 oz, not 567 oz or 567 servings.
    mutating func changeServingUnit(to unit: String) {
        let old = normalizedRecipeMeasurement(amount: servingAmount, unit: servingUnit)
        let new = normalizedRecipeMeasurement(amount: 1, unit: unit)
        if let old, let new, old.isWeight == new.isWeight {
            if old.value / servingAmount != new.value { servingAmount = max((old.value / new.value * 100).rounded() / 100, 0.01) }
        } else if let new, new.isWeight, let weight = ingredientWeight {
            servingAmount = max((weight / new.value * 100).rounded() / 100, 0.01)
        } else if old?.isWeight == true {
            servingAmount = 1
        }
        servingUnit = unit
    }
}

extension RecipeIngredient {
    func withNewID() -> RecipeIngredient {
        RecipeIngredient(
            sourceQuickAddID: sourceQuickAddID, name: name, baseCalories: baseCalories, baseNutrients: baseNutrients,
            baseServingAmount: baseServingAmount, servingUnit: servingUnit, logMultiplier: logMultiplier,
            estimatedNutrients: estimatedNutrients
        )
    }

    init(_ portion: CanopyPortion, id: UUID = UUID()) {
        var savedID: UUID?
        if case let .saved(id) = portion.food.origin { savedID = id }
        self.init(
            id: id,
            sourceQuickAddID: savedID,
            name: portion.food.name,
            baseCalories: Int(portion.food.calories.rounded()),
            baseNutrients: portion.food.nutrients.mapValues { Int($0.rounded()) },
            baseServingAmount: portion.food.servingAmount,
            servingUnit: portion.food.servingUnit,
            logMultiplier: portion.scale,
            estimatedNutrients: portion.food.estimatedNutrients
        )
    }
}

struct CanopyFoodLibrary {
    /// Saved foods, recipes and past entries, most recent first.
    var foods: [CanopyFood] = []
    /// Distinct logged foods, newest first.
    var recent: [CanopyFood] = []
    var suggestions: [MealGroup: [CanopyFood]] = [:]

    /// Foods for the text typed so far, best first. Foods that only match by allowing for a typo come last.
    static func matches(_ foods: [CanopyFood], query: String) -> [CanopyFood] {
        CanopyFoodQuery(query)?.matches(in: foods) ?? []
    }

    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            // "Reese's" is one word, however it is typed.
            .filter { !"'\u{2019}\u{2018}`".contains($0) }
            .components(separatedBy: .alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// Where the food screens look foods up. Filled in by `ContentView`.
struct CanopyFoodSources {
    let library: () -> CanopyFoodLibrary
    /// What to offer in an ingredient's place, given the library.
    let swaps: (RecipeIngredient, Recipe, CanopyFoodLibrary) -> CanopySwaps
    /// The saved recipe this one is a portion of, or nil when it isn't saved or has changed since.
    let savedRecipe: (Recipe) -> Recipe?
    let lookUpBarcode: (String) async throws -> CanopyFood
    let estimateText: (String) async throws -> [CanopyPortion]
    let estimatePhotos: ([Data]) async throws -> [CanopyPortion]
}
