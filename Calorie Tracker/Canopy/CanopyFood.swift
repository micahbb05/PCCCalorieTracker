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
    /// What is logged most often at each meal.
    var usual: [MealGroup: [CanopyFood]] = [:]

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

/// Packaged foods for the text being typed.
@Observable
final class CanopyPackagedSearch {
    enum State { case idle, loading, loaded, failed }

    private(set) var foods: [CanopyFood] = []
    private(set) var state = State.idle

    func search(_ text: String) async {
        guard text.count >= 3 else {
            foods = []
            state = .idle
            return
        }
        state = .loading
        do {
            // Your own foods match at once; the online search waits for a pause in typing.
            try await Task.sleep(for: .milliseconds(600))
            let results = try await PackagedFoodSearch.shared.search(text)
            try Task.checkCancellation()
            foods = results.map {
                CanopyFood(
                    id: $0.id,
                    name: $0.name,
                    source: $0.brand,
                    calories: $0.calories,
                    nutrients: $0.nutrientValues,
                    servingAmount: $0.servingAmount,
                    servingUnit: $0.servingUnit,
                    origin: .packaged
                )
            }
            state = .loaded
        } catch {
            guard !Task.isCancelled else { return }
            foods = []
            state = .failed
        }
    }
}
