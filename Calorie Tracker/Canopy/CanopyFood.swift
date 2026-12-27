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
    /// What the package calls `servingAmount`, such as 1 slice.
    var servingCount: CanopyServingCount?
    /// What `servingAmount` weighs, or its volume, when its unit doesn't say.
    var metricServing: (amount: Double, unit: String)?
    /// The other ways the food list can measure it.
    var units: FoodUnits?
    /// What the restaurant calls it, without the restaurant or the size that `name` has.
    var menuName: String?
    /// The amount offered first: what was eaten last time, or the serving itself.
    var usualAmount: Double
    /// Logged before, so the usual amount is what was eaten.
    var wasEaten = false
    var logCount = 0
    /// The usual amount is the one typed in search.
    var hasTypedAmount = false
    var describeIDs: [String] = []
    /// Worked out by this iPhone's own model.
    var isEstimatedHere = false
    /// Its serving is a whole package, so picking it asks how much first.
    var asksAmount = false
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
        describeIDs = recipe.ingredients.flatMap { $0.describeIDs ?? [] }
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
        describeIDs = ingredient.describeIDs ?? []
    }

    /// Not one of your own foods, so its brand and calories are news, and its unit can still be chosen.
    var isNew: Bool {
        switch origin {
        case .packaged, .estimate: true
        case .saved, .recipe, .logged: false
        }
    }

    /// Logged but never saved, and only as a serving, which doesn't say how much food that was.
    var isUnmeasuredRecent: Bool {
        guard case .logged = origin, servingCount == nil, metricServing == nil else { return false }
        return ["serving", "portion", "order", "meal"].contains(FoodUnits.plain(servingUnit))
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

    /// The one place Canopy turns a portion into a log entry, in the format both interfaces share.
    func entry(meal: MealGroup, id: UUID = UUID(), date: Date, timeZoneOffset: Int?) -> MealEntry {
        if let recipe { return recipe.entry(meal: meal, id: id, date: date, timeZoneOffset: timeZoneOffset) }
        let unit = food.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let count = ContentView.isCountBasedServingUnit(unit) ? ContentView.inferredLoggedItemCount(from: amount) : 1
        var entry = MealEntry(
            id: id,
            name: food.name,
            calories: calories,
            nutrientValues: nutrients,
            loggedCount: count > 1 ? count : nil,
            servingAmount: amount,
            servingUnit: unit.isEmpty ? "serving" : unit,
            createdAt: date,
            mealGroup: meal,
            timeZoneOffset: timeZoneOffset,
            exactNutrition: exactNutrition
        )
        entry.estimatedNutrients = food.estimatedNutrients
        return entry
    }
}

extension Recipe {
    func entry(meal: MealGroup, id: UUID = UUID(), date: Date, timeZoneOffset: Int?) -> MealEntry {
        MealEntry(
            id: id,
            name: name,
            calories: totalCalories,
            nutrientValues: totalNutrients,
            loggedRecipe: self,
            createdAt: date,
            mealGroup: meal,
            timeZoneOffset: timeZoneOffset
        )
    }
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
        return Recipe(name: copyName, ingredients: ingredients.map { $0.withNewID() }, servingAmount: servingAmount, servingUnit: servingUnit, steps: steps, link: link)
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

    /// Every ingredient changed by the same share, to come to these calories.
    func reaching(calories: Double) -> Recipe {
        totalCalories > 0 ? scaled(by: calories / Double(totalCalories)) : self
    }

    /// With ingredients measured in grams at the nearest whole one. Other units stay exact.
    /// So does less than half a gram, which rounding would drop.
    func inWholeGrams() -> Recipe {
        var copy = self
        copy.ingredients = ingredients.map { ingredient in
            var ingredient = ingredient
            let grams = ingredient.loggedServingAmount.rounded()
            if grams > 0, ["g", "gram", "grams", "grms"].contains(CanopyUnit(ingredient.servingUnit).name.replacing(".", with: "")) {
                ingredient.logMultiplier = grams / ingredient.baseServingAmount
            }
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
        describeIDs = portion.food.describeIDs.isEmpty ? nil : portion.food.describeIDs
    }
}

struct CanopyFoodLibrary {
    /// Saved foods, recipes and past entries, most recent first.
    var foods: [CanopyFood] = []
    /// Distinct logged foods, newest first, without names too vague to log again.
    var recent: [CanopyFood] = []
    var suggestions: [MealGroup: [CanopyFood]] = [:]
    /// The meals each saved recipe is usually logged to. One that was never logged has none.
    var recipeMeals: [UUID: Set<MealGroup>] = [:]

    /// Saved recipes, latest used first, with up to five usually logged to this meal apart from the rest.
    func recipes(for meal: MealGroup) -> (usual: [CanopyFood], others: [CanopyFood]) {
        var usual: [CanopyFood] = [], others: [CanopyFood] = []
        for food in foods {
            guard case let .recipe(recipe) = food.origin else { continue }
            if usual.count < 5, recipeMeals[recipe.id]?.contains(meal) == true { usual.append(food) } else { others.append(food) }
        }
        return (usual, others)
    }

    /// A meal is usual for a recipe when at least a third of its latest logs were to it, so one can have two.
    /// - Parameter history: Past entries, newest first.
    static func usualMeals(of recipes: [Recipe], history: [MealEntry]) -> [UUID: Set<MealGroup>] {
        let saved = Set(recipes.map(\.id))
        let byName = Dictionary(grouping: recipes, by: { $0.name.lowercased() }).mapValues { $0.map(\.id) }
        var logs: [UUID: [MealGroup]] = [:]
        for entry in history {
            // Two recipes can share a name, so the one that was logged comes before any that only sound like it.
            let ids = if let id = entry.loggedRecipe?.id, saved.contains(id) { [id] } else { byName[entry.name.lowercased()] ?? [] }
            for id in ids where logs[id, default: []].count < 20 { logs[id, default: []].append(entry.mealGroup) }
        }
        return logs.mapValues { meals in
            Set(MealGroup.allCases.filter { meal in meals.count { $0 == meal } * 3 >= meals.count })
        }
    }

    /// Every food that can be logged, most recent first, each with the amount eaten last time.
    /// - Parameter history: Past entries, newest first.
    static func gather(recipes: [Recipe], saved: [QuickAddFood], history: [MealEntry]) -> (foods: [CanopyFood], byName: [String: CanopyFood]) {
        func key(_ name: String) -> String { name.lowercased() }
        let byName = Dictionary(grouping: history) { key($0.name) }

        /// Offers the amount eaten last time, when it was logged in the same unit.
        func withHistory(_ food: CanopyFood) -> CanopyFood {
            var food = food
            food.logCount = byName[key(food.name)]?.count ?? 0
            let unit = CanopyUnit(food.servingUnit).label(for: 2)
            for entry in (byName[key(food.name)] ?? []).prefix(30) {
                guard let serving = CanopyRecentCleanup.serving(of: entry),
                      let amount = serving.amount, amount > 0, let entryUnit = serving.unit, CanopyUnit(entryUnit).label(for: 2) == unit else { continue }
                // Skip entries whose calories don't fit this food, such as an older version of it.
                let expected = food.calories * amount / food.servingAmount
                guard abs(Double(entry.calories) - expected) <= max(expected * 0.25, 15) else { continue }
                food.usualAmount = amount
                food.wasEaten = true
                break
            }
            return food
        }

        var dated: [(food: CanopyFood, date: Date)] = []
        var foodByName: [String: CanopyFood] = [:]
        func add(_ food: CanopyFood, _ date: Date) {
            let food = withHistory(food)
            dated.append((food, date))
            if foodByName[key(food.name)] == nil { foodByName[key(food.name)] = food }
        }
        func lastUse(_ name: String, _ date: Date) -> Date { max(date, byName[key(name)]?.first?.createdAt ?? .distantPast) }

        for recipe in recipes { add(CanopyFood(recipe), lastUse(recipe.name, recipe.lastUsedAt)) }
        for item in saved { add(CanopyFood(item), lastUse(item.name, item.lastUsedAt)) }
        for (name, logged) in byName where foodByName[name] == nil {
            guard let entry = logged.first, let food = CanopyRecentCleanup.food(from: logged, id: "logged-\(name)") else { continue }
            add(food, entry.createdAt)
        }
        // Two recipes can share a name. The one offered again is the one that was logged.
        for (name, logged) in byName {
            guard let id = logged.first?.loggedRecipe?.id,
                  let food = dated.first(where: { $0.food.id == "recipe-\(id)" })?.food, key(food.name) == name else { continue }
            foodByName[name] = food
        }
        return (dated.sorted { $0.date > $1.date }.map(\.food), foodByName)
    }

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
    let previewDescription: (String) async throws -> [CanopyPortion]
    let estimateText: (String) async throws -> [CanopyPortion]
    /// Free and without a connection, but less accurate.
    let estimateHere: (String) async throws -> [CanopyPortion]
    let estimatePhotos: ([Data]) async throws -> [CanopyPortion]
}
