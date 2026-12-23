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
    var origin: Origin
    /// The name as search compares it, worked out once because the log can hold thousands of foods.
    let searchName: String
    let searchWords: [Substring]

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
            logMultiplier: portion.scale
        )
    }
}

struct CanopyFoodLibrary {
    /// Saved foods, recipes and past entries, most recent first.
    var foods: [CanopyFood] = []
    /// Distinct logged foods, newest first.
    var recent: [CanopyFood] = []
    var suggestions: [MealGroup: [CanopyFood]] = [:]

    static func matches(_ foods: [CanopyFood], query: String) -> [CanopyFood] {
        let query = normalized(query)
        let words = query.split(separator: " ")
        guard !words.isEmpty else { return [] }
        return foods
            .compactMap { food -> (food: CanopyFood, rank: Int)? in
                guard words.allSatisfy({ word in food.searchWords.contains { $0.hasPrefix(word) } }) else { return nil }
                return (food, food.searchName == query ? 0 : food.searchName.hasPrefix(query) ? 1 : 2)
            }
            .enumerated()
            .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map(\.element.food)
    }

    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .components(separatedBy: .alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// Where the food screens look foods up. Filled in by `ContentView`.
struct CanopyFoodSources {
    let library: () -> CanopyFoodLibrary
    let lookUpBarcode: (String) async throws -> CanopyFood
    let estimateText: (String) async throws -> [CanopyPortion]
    let estimatePhotos: ([Data]) async throws -> [CanopyPortion]
}
