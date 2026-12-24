import Foundation

/// Foods to offer first when swapping an ingredient.
struct CanopySwaps {
    /// Foods that have been in this ingredient's place before, most used first.
    var used: [CanopyFood] = []
    /// Foods swapped for it in other recipes, then foods much like it.
    var suggested: [CanopyFood] = []

    private static let limit = 5

    init() {}

    /// Swapping keeps an ingredient's id, so every logged version of a recipe shows what was in each place.
    /// - Parameters:
    ///   - versions: Every recipe as it was logged, newest first, then the saved ones.
    ///   - foods: The person's own foods, most recent first.
    init(for ingredient: RecipeIngredient, in recipe: Recipe, versions: [Recipe], foods: [CanopyFood]) {
        struct Place: Hashable { let recipe: UUID, ingredient: UUID }
        let current = Self.key(ingredient.name)

        // What has been used in this very place.
        var times: [String: Int] = [:]
        for version in versions where version.id == recipe.id {
            guard let other = version.ingredients.first(where: { $0.id == ingredient.id }), Self.key(other.name) != current else { continue }
            let name = Self.key(other.name)
            times[name, default: 0] += 1
            if times[name] == 1 { used.append(Self.food(other, amountScale: Self.scale(from: version, to: recipe))) }
        }
        used = used.enumerated()
            .sorted { (-times[Self.key($0.element.name)]!, $0.offset) < (-times[Self.key($1.element.name)]!, $1.offset) }
            .prefix(Self.limit)
            .map(\.element)

        var skipped = Set(used.map { Self.key($0.name) } + recipe.ingredients.map { Self.key($0.name) } + [current])

        // What has taken its place in other recipes.
        var places: [Place: [RecipeIngredient]] = [:]
        var ingredients: [String: RecipeIngredient] = [:]
        for version in versions {
            for other in version.ingredients {
                places[Place(recipe: version.id, ingredient: other.id), default: []].append(other)
                if ingredients[Self.key(other.name)] == nil { ingredients[Self.key(other.name)] = other }
            }
        }
        var swapped: [String: Int] = [:]
        for others in places.values where others.contains(where: { Self.key($0.name) == current }) {
            for name in Set(others.map { Self.key($0.name) }) where !skipped.contains(name) { swapped[name, default: 0] += 1 }
        }
        let foodByName = Dictionary(foods.map { (Self.key($0.name), $0) }, uniquingKeysWith: { first, _ in first })
        func food(_ name: String) -> CanopyFood? { foodByName[name] ?? ingredients[name].map { Self.food($0) } }
        suggested = swapped.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.compactMap { food($0.key) }
        skipped.formUnion(swapped.keys)

        // Foods like it, by name and by where the calories come from.
        let words = Self.words(ingredient.name)
        let nutrients = ingredient.baseNutrients.mapValues(Double.init)
        let candidates = foods.filter { $0.recipe == nil }.map { (Self.key($0.name), $0) }
            + ingredients.sorted { $0.key < $1.key }.filter { foodByName[$0.key] == nil }.map { ($0.key, Self.food($0.value)) }
        var alike: [(food: CanopyFood, score: Double)] = []
        for (name, food) in candidates {
            guard !CanopyFoodSuggestions.isPlaceholder(name), skipped.insert(name).inserted else { continue }
            let sharesWord = !words.isDisjoint(with: Self.words(name))
            let isIngredient = ingredients[name] != nil
            let likeness = Self.likeness(nutrients, Double(ingredient.baseCalories), food.nutrients, food.calories)
            guard sharesWord ? likeness ?? 1 >= 0.6 : isIngredient && likeness ?? 0 >= 0.85 else { continue }
            alike.append((food, (likeness ?? 0.6) + (sharesWord ? 1 : 0) + (isIngredient ? 0.4 : 0)))
        }
        suggested += alike.enumerated()
            .sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }
            .map(\.element.food)
        suggested = Array(suggested.prefix(Self.limit))
    }

    static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    private static func food(_ ingredient: RecipeIngredient, amountScale: Double = 1) -> CanopyFood {
        CanopyFood(
            id: "swap-\(key(ingredient.name))",
            name: ingredient.name,
            calories: ingredient.baseCalories,
            nutrients: ingredient.baseNutrients,
            servingAmount: ingredient.baseServingAmount,
            servingUnit: ingredient.servingUnit,
            usualAmount: ingredient.loggedServingAmount > 0
                ? max((ingredient.loggedServingAmount * amountScale * 100).rounded() / 100, 0.01) : ingredient.baseServingAmount,
            origin: ingredient.sourceQuickAddID.map { .saved($0) } ?? .logged(nil)
        )
    }

    /// Half a recipe may have been logged, so amounts are brought to this recipe's size by the ingredients they share.
    private static func scale(from version: Recipe, to recipe: Recipe) -> Double {
        let ratios = recipe.ingredients.compactMap { now -> Double? in
            guard let then = version.ingredients.first(where: { $0.id == now.id && key($0.name) == key(now.name) }),
                  then.servingUnit == now.servingUnit, then.loggedServingAmount > 0, now.loggedServingAmount > 0 else { return nil }
            return now.loggedServingAmount / then.loggedServingAmount
        }.sorted()
        return ratios.isEmpty ? 1 : ratios[ratios.count / 2]
    }

    /// How a food is cooked or sold says little about what it is.
    private static let plainWords: Set<String> = [
        "and", "with", "of", "the", "in", "raw", "cooked", "grilled", "baked", "roasted", "fried", "organic", "fresh", "frozen",
        "free", "low", "reduced", "fat", "nonfat", "lean", "whole", "large", "small", "medium", "plain", "style", "light",
    ]

    private static func words(_ name: String) -> Set<Substring> {
        Set(CanopyFoodLibrary.normalized(name).split(separator: " ").filter { $0.count > 2 && !plainWords.contains(String($0)) })
    }

    /// 1 when both get their calories from the same places. Nil when too few nutrients are known to tell.
    private static func likeness(_ a: [String: Double], _ aCalories: Double, _ b: [String: Double], _ bCalories: Double) -> Double? {
        guard aCalories > 0, bCalories > 0 else { return nil }
        let gaps = ["g_protein": 4.0, "g_carbs": 4, "g_fat": 9].compactMap { key, calories -> Double? in
            guard let a = a[key], let b = b[key] else { return nil }
            return abs(a * calories / aCalories - b * calories / bCalories)
        }
        return gaps.count < 2 ? nil : max(1 - gaps.reduce(0, +) / 2, 0)
    }
}
