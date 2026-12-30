import XCTest
@testable import Calorie_Tracker

/// Where a day's nutrients came from, recipes made from picked foods, and copies of recipes.
@MainActor
final class CanopyNutrientAndRecipeTests: XCTestCase {
    func testWhatIsLeftOfANutrientOnlyGoesOverALimit() {
        func left(_ key: String, _ eaten: Int, _ planned: Int) -> CanopyNutrientToday.Left {
            CanopyNutrientToday(nutrient: NutrientCatalog.definition(for: key), eaten: eaten, goal: 100).left(planned: planned)
        }
        XCTAssertEqual(left("mg_sodium", 60, 30), .left(10))
        XCTAssertEqual(left("mg_sodium", 60, 40), .left(0))
        XCTAssertEqual(left("mg_sodium", 60, 55), .over(15))
        XCTAssertEqual(left("g_carbs", 60, 30), .left(10))
        XCTAssertEqual(left("g_carbs", 60, 40), .reached)
        XCTAssertEqual(left("g_carbs", 60, 55), .reached)
    }

    private func entry(_ name: String, _ nutrients: [String: Int]) -> MealEntry {
        MealEntry(id: UUID(), name: name, calories: 100, nutrientValues: nutrients, createdAt: Date(), mealGroup: .lunch)
    }

    private func food(_ name: String, _ calories: Int, _ protein: Int, _ amount: Double, _ unit: String) -> CanopyFood {
        CanopyFood(name: name, calories: calories, nutrients: ["g_protein": protein], servingAmount: amount, servingUnit: unit, origin: .packaged)
    }

    // MARK: Nutrients

    func testSourcesAreGroupedAndSortedAndAddUp() {
        let entries = [
            entry("Eggs", ["g_protein": 12, "mg_sodium": 140]), entry("Chicken", ["g_protein": 53]),
            entry("eggs ", ["g_protein": 18]), entry("Rice", ["g_protein": 0]), entry("Apple", [:]), entry("Beans", ["g_protein": 8, "mg_sodium": 210]),
        ]
        for (key, names, amounts) in [("g_protein", ["Chicken", "Eggs", "Beans"], [53, 30, 8]), ("mg_sodium", ["Beans", "Eggs"], [210, 140]), ("g_fiber", [], [])] {
            let sources = CanopyNutrientSources(NutrientCatalog.definition(for: key), goal: 100, entries: entries) { $0.nutrientValues[key] ?? 0 }
            XCTAssertEqual(sources.sources.map(\.name), names, key)
            XCTAssertEqual(sources.sources.map(\.amount), amounts, key)
            XCTAssertEqual(sources.total, entries.reduce(0) { $0 + ($1.nutrientValues[key] ?? 0) }, key)
        }
    }

    // MARK: Save as recipe

    func testRecipeFromPickedFoodsKeepsTheirAmounts() {
        let picked = [
            CanopyPortion(food("Chicken", 187, 35, 4, "oz"), amount: 6),
            CanopyPortion(food("Rice", 195, 4, 150, "g"), amount: 200),
        ]
        let recipe = Recipe(name: " Chicken Bowl ", portions: picked)
        XCTAssertEqual(recipe.name, "Chicken Bowl")
        XCTAssertEqual(recipe.ingredients.map(\.loggedServingAmount), [6, 200])
        XCTAssertEqual(recipe.totalCalories, picked.reduce(0) { $0 + $1.calories }, accuracy: 1)
        // 6 oz is 170 g.
        XCTAssertEqual(recipe.servingUnit, "g")
        XCTAssertEqual(recipe.servingAmount, 370, accuracy: 1)

        // Picked in place of the foods, it logs the same meal.
        let portion = CanopyPortion(CanopyFood(recipe))
        XCTAssertEqual(portion.calories, recipe.totalCalories)
        XCTAssertEqual(portion.recipe, recipe)
    }

    func testPickedRecipeAddsItsIngredients() {
        let bowl = Recipe(name: "Bowl", portions: [CanopyPortion(food("Beef", 280, 26, 4, "oz")), CanopyPortion(food("Salsa", 20, 1, 1, "serving"))])
        XCTAssertEqual(bowl.servingUnit, "serving")
        let half = CanopyPortion(CanopyFood(bowl), amount: 0.5)
        let recipe = Recipe(name: "Plate", portions: [half, CanopyPortion(food("Chips", 150, 2, 28, "g"))])
        XCTAssertEqual(recipe.ingredients.map(\.name), ["Beef", "Salsa", "Chips"])
        XCTAssertEqual(recipe.ingredients[0].loggedServingAmount, 2, accuracy: 0.001)
        XCTAssertEqual(recipe.totalCalories, 300, accuracy: 1)
        XCTAssertTrue(Set(recipe.ingredients.map(\.id)).isDisjoint(with: bowl.ingredients.map(\.id)))
    }

    // MARK: Duplicate

    func testDuplicateIsSeparateAndNamedApart() {
        let bowl = Recipe(name: "Rice Bowl", ingredients: Recipe(name: "x", portions: [CanopyPortion(food("Rice", 195, 4, 150, "g"))]).ingredients, servingAmount: 2, servingUnit: "bowls")
        let copy = bowl.duplicated(besides: [bowl])
        XCTAssertEqual(copy.name, "Rice Bowl copy")
        XCTAssertNotEqual(copy.id, bowl.id)
        XCTAssertNotEqual(copy.ingredients[0].id, bowl.ingredients[0].id)
        XCTAssertEqual(copy.totalNutrients, bowl.totalNutrients)
        XCTAssertEqual(copy.totalCalories, bowl.totalCalories)
        XCTAssertEqual(copy.servingAmount, 2)
        XCTAssertEqual(copy.servingUnit, "bowls")
        XCTAssertEqual(bowl.duplicated(besides: [bowl, copy]).name, "Rice Bowl copy 2")
    }
}
