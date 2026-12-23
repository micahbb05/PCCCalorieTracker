import XCTest
@testable import Calorie_Tracker

/// Canopy writes the same records as the original interface, so amounts and formats must match.
@MainActor
final class CanopyFoodTests: XCTestCase {
    private func ingredient(_ name: String, _ calories: Int, _ amount: Double) -> RecipeIngredient {
        RecipeIngredient(name: name, baseCalories: calories, baseNutrients: ["g_protein": 26], baseServingAmount: amount, servingUnit: "oz")
    }

    func testPortionScalesFromServing() {
        let chicken = CanopyFood(name: "Chicken", calories: 187, nutrients: ["g_protein": 35], servingAmount: 4, servingUnit: "oz", origin: .packaged)
        let portion = CanopyPortion(chicken, amount: 6)
        XCTAssertEqual(portion.calories, 281)
        XCTAssertEqual(portion.nutrients["g_protein"], 53)
        XCTAssertEqual(CanopyPortion(chicken).calories, 187)
    }

    func testScaledRecipeKeepsIngredientsAndDecodes() throws {
        let recipe = Recipe(name: "Bowl", ingredients: [ingredient("Chicken", 200, 4), ingredient("Rice", 100, 2)], servingAmount: 2, servingUnit: "serving")
        let half = recipe.scaled(by: 0.5)
        XCTAssertEqual(half.totalCalories, 150)
        XCTAssertEqual(half.servingAmount, 1)
        XCTAssertEqual(half.id, recipe.id)
        XCTAssertEqual(half.ingredients.map(\.id), recipe.ingredients.map(\.id))
        XCTAssertEqual(half.ingredients[0].loggedServingAmount, 2)

        let entry = MealEntry(id: UUID(), name: half.name, calories: half.totalCalories, nutrientValues: half.totalNutrients, loggedRecipe: half, createdAt: Date(timeIntervalSince1970: 1_000), mealGroup: .lunch)
        let decoded = try JSONDecoder().decode(MealEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(decoded, entry)
    }

    func testPortionBecomesIngredient() {
        let id = UUID()
        let food = CanopyFood(name: "Oats", calories: 150, nutrients: ["g_carbs": 27], servingAmount: 40, servingUnit: "g", origin: .saved(id))
        let ingredient = RecipeIngredient(CanopyPortion(food, amount: 60))
        XCTAssertEqual(ingredient.loggedCalories, 225)
        XCTAssertEqual(ingredient.loggedServingAmount, 60, accuracy: 0.001)
        XCTAssertEqual(ingredient.sourceQuickAddID, id)
    }

    func testSearchFindsRecipesByWordStart() {
        let foods = ["Chicken breast", "Rice bowl", "Chicken rice bowl"].map {
            CanopyFood(name: $0, calories: 1, nutrients: [:], servingAmount: 1, servingUnit: nil, origin: .logged(nil))
        }
        XCTAssertEqual(CanopyFoodLibrary.matches(foods, query: "ri bo").map(\.name), ["Rice bowl", "Chicken rice bowl"])
        XCTAssertEqual(CanopyFoodLibrary.matches(foods, query: "chick").count, 2)
    }

    func testSetupAsksOnlyForWhatHealthIsMissing() {
        var body = CanopyBodyDetails()
        let filled = body.fill(age: 30, sex: nil, heightInches: 70, weightPounds: 20)
        XCTAssertEqual(filled, [.age, .height])
        XCTAssertEqual([body.feet, body.inches, body.weight], [5, 10, 0])
        XCTAssertNil(body.profile)
        body.sex = .male
        body.weight = 170
        XCTAssertEqual(body.profile, BMRProfile(age: 30, sex: .male, heightFeet: 5, heightInches: 10, weightPounds: 170))
    }
}
