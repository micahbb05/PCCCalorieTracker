import Foundation

/// Keeps vague names and impossible servings out of the foods offered again. The log itself is never changed.
enum CanopyRecentCleanup {
    // MARK: Names

    /// Words that could be nearly anything, so logging them again says little.
    private static let vague: Set<String> = [
        "snacks", "snacking", "dessert", "drink", "drinks", "other", "misc", "etc", "item", "items", "entry", "burn",
        "leftovers", "toppings", "bites", "sauce", "candy", "plate", "bowl", "sandwich", "wrap", "sub", "salad", "soup",
    ]
    /// A restaurant alone doesn't say what was eaten there.
    private static let restaurants: Set<String> = [
        "applebees", "burger king", "cava", "chick fil a", "chilis", "chipotle", "costco", "cracker barrel", "dunkin",
        "five guys", "kfc", "mcdonalds", "olive garden", "panda express", "panera", "popeyes", "publix", "raising canes",
        "sonic", "starbucks", "subway", "taco bell", "texas roadhouse", "waffle house", "wawa", "wendys", "zaxbys",
    ]
    private static let mealWords: Set<Substring> = ["meal", "breakfast", "brunch", "lunch", "dinner", "food", "order"]
    private static let totals = ["estimated total", "total breakfast", "total lunch", "total dinner", "total meal", "total calories"]

    /// Only whole names count: "Snack" is vague and "Snack mix" isn't.
    static func isVague(_ name: String) -> Bool {
        if CanopyFoodSuggestions.isPlaceholder(name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)) { return true }
        let plain = CanopyFoodLibrary.normalized(name)
        if plain.isEmpty || vague.contains(plain) || totals.contains(where: { plain == $0 || plain.hasPrefix($0 + " ") }) { return true }
        // "Chipotle Meal" is as vague as "Chipotle".
        var words = plain.split(separator: " ")
        while let last = words.last, mealWords.contains(last) { words.removeLast() }
        return words.isEmpty || restaurants.contains(words.joined(separator: " "))
    }

    // MARK: Servings

    private static let gramsPerOunce = 28.3495

    /// The amount an entry was logged in, corrected when that can be done exactly. Nil when it can't be right.
    static func serving(of entry: MealEntry) -> (amount: Double?, unit: String?)? {
        if let recipe = entry.loggedRecipe { return (recipe.servingAmount, recipe.servingUnit) }
        guard let amount = entry.servingAmount else { return (nil, entry.servingUnit) }
        guard amount.isFinite, amount > 0 else { return nil }
        let unit = entry.servingUnit ?? ""
        guard let size = normalizedRecipeMeasurement(amount: amount, unit: unit) else { return (amount, entry.servingUnit) }
        if let grams = gramsSavedAsOunces(amount, unit: unit) { return (grams, "g") }
        // Pure fat has 9 calories in a gram. A few more allow for rounding on small amounts.
        return Double(entry.calories) <= size.value * 9.2 + 5 ? (amount, entry.servingUnit) : nil
    }

    /// Some weights were turned into ounces but still called grams, so 100 g was saved as 3.527399072294044 g.
    /// Only a conversion leaves that many decimals and comes back to a round weight.
    private static func gramsSavedAsOunces(_ amount: Double, unit: String) -> Double? {
        guard ["g", "gram", "grams"].contains(unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()),
              abs(amount * 10_000 - (amount * 10_000).rounded()) > 0.001 else { return nil }
        let grams = amount * gramsPerOunce
        let rounded = (grams * 10).rounded() / 10
        return rounded > 0 && abs(grams - rounded) < 0.0002 ? rounded : nil
    }

    /// The latest version of a food whose serving makes sense, or the latest one as a single serving.
    /// - Parameter logged: Every time it was logged, newest first.
    static func food(from logged: [MealEntry], id: String) -> CanopyFood? {
        for entry in logged {
            guard let serving = serving(of: entry) else { continue }
            var food = CanopyFood(entry, id: id)
            if let amount = serving.amount, amount != food.servingAmount {
                food.servingAmount = max(amount, 0.01)
                food.usualAmount = food.servingAmount
                food.servingUnit = serving.unit ?? food.servingUnit
            }
            return food
        }
        guard let latest = logged.first else { return nil }
        var food = CanopyFood(latest, id: id)
        (food.servingAmount, food.usualAmount, food.servingUnit) = (1, 1, "serving")
        return food
    }
}
