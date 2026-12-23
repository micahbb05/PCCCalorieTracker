import XCTest
@testable import Calorie_Tracker

/// Canopy writes the same records as the original interface, so amounts and formats must match.
@MainActor
final class CanopyFoodTests: XCTestCase {
    private func ingredient(_ name: String, _ calories: Int, _ amount: Double) -> RecipeIngredient {
        RecipeIngredient(name: name, baseCalories: calories, baseNutrients: ["g_protein": 26], baseServingAmount: amount, servingUnit: "oz")
    }

    func testIngredientAmountCanReachZeroAndIncreaseAgain() {
        for unit in ["serving", "g", "oz", "cup", "kg"] {
            let ingredient = CanopyUnit(unit, allowsZero: true)
            XCTAssertTrue(ingredient.accepts(0))
            XCTAssertFalse(ingredient.accepts(-1))
            XCTAssertEqual(ingredient.lowestMark, 0)
            for amount in [0, ingredient.mark / 2, ingredient.mark] {
                XCTAssertEqual(ingredient.previousAmount(before: amount), 0, unit)
            }
            XCTAssertGreaterThan(ingredient.nextAmount(after: 0), 0)

            let regular = CanopyUnit(unit)
            XCTAssertFalse(regular.accepts(0))
            XCTAssertEqual(regular.lowestMark, 1)
            XCTAssertEqual(regular.previousAmount(before: regular.mark), regular.mark)
        }
    }

    func testZeroIngredientSurvivesSavingWithoutAddingNutritionOrWeight() throws {
        var omitted = ingredient("Cheese", 110, 1)
        omitted.logMultiplier = 0
        let recipe = Recipe(name: "Lunch", ingredients: [ingredient("Chicken", 187, 4), omitted])
        let saved = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
        XCTAssertEqual(saved.ingredients.last?.loggedServingAmount, 0)
        XCTAssertEqual(saved.totalCalories, 187)
        XCTAssertEqual(saved.totalNutrients["g_protein"], 26)
        XCTAssertEqual(saved.ingredientWeight, 4 * 28.3495)
        XCTAssertEqual(saved.scaled(by: 2).ingredients.last?.loggedServingAmount, 0)
    }

    func testPortionScalesFromServing() {
        let chicken = CanopyFood(name: "Chicken", calories: 187, nutrients: ["g_protein": 35], servingAmount: 4, servingUnit: "oz", origin: .packaged)
        let portion = CanopyPortion(chicken, amount: 6)
        XCTAssertEqual(portion.calories, 281)
        XCTAssertEqual(portion.nutrients["g_protein"], 53)
        XCTAssertEqual(CanopyPortion(chicken).calories, 187)
    }

    func testCorrectingServingSizeKeepsItsNutrition() {
        let bar = CanopyFood(name: "Bar", calories: 120, nutrients: ["g_protein": 10], servingAmount: 30, servingUnit: "g", origin: .packaged)

        var oneServing = CanopyPortion(bar)
        XCTAssertTrue(oneServing.isOneServing)
        oneServing.setServingSize(40, keepingOneServing: true)
        XCTAssertEqual(oneServing.amount, 40)
        XCTAssertEqual(oneServing.calories, 120)
        XCTAssertEqual(oneServing.nutrients["g_protein"], 10)

        // An amount already chosen stays, even while the new size passes through it.
        var chosen = CanopyPortion(bar, amount: 60)
        XCTAssertFalse(chosen.isOneServing)
        XCTAssertEqual(chosen.calories, 240)
        for size in [4.0, 60, 40] { chosen.setServingSize(size, keepingOneServing: false) }
        XCTAssertEqual(chosen.amount, 60)
        XCTAssertEqual(chosen.food.calories, 120)
        XCTAssertEqual(chosen.calories, 180)
        XCTAssertEqual(chosen.nutrients["g_protein"], 15)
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

    func testSwappingIngredientKeepsItsPlaceAndTheRest() {
        var recipe = Recipe(name: "Bowl", ingredients: [ingredient("Chicken", 200, 4), ingredient("Rice", 100, 2)])
        let ids = recipe.ingredients.map(\.id)
        let turkey = CanopyFood(name: "Turkey", calories: 120, nutrients: ["g_protein": 26], servingAmount: 4, servingUnit: "oz", origin: .packaged)
        recipe.swapIngredient(ids[0], for: CanopyPortion(turkey, amount: 6))
        XCTAssertEqual(recipe.ingredients.map(\.name), ["Turkey", "Rice"])
        XCTAssertEqual(recipe.ingredients.map(\.id), ids)
        XCTAssertEqual(recipe.totalCalories, 280)
        XCTAssertEqual(recipe.totalNutrients["g_protein"], 65)
    }

    private func weighed(_ amount: Double, _ unit: String) -> RecipeIngredient {
        RecipeIngredient(name: "Food", baseCalories: 100, baseNutrients: [:], baseServingAmount: amount, servingUnit: unit)
    }

    func testRecipeMakesTheTotalWeightOfItsIngredients() {
        var recipe = Recipe(name: "Bowl")
        XCTAssertTrue(recipe.hasAutomaticServing)

        recipe.ingredients = [weighed(100, "g"), weighed(4, "oz"), weighed(1, "lb")]
        XCTAssertFalse(recipe.hasAutomaticServing)
        recipe.useAutomaticServing()
        XCTAssertEqual(recipe.servingAmount, 667)
        XCTAssertEqual(recipe.servingUnit, "g")
        XCTAssertTrue(recipe.hasAutomaticServing)
        XCTAssertTrue(recipe.scaled(by: 0.37).hasAutomaticServing)

        // One ingredient without a weight means the total isn't known.
        recipe.ingredients.append(weighed(1, "cup"))
        XCTAssertNil(recipe.ingredientWeight)
        recipe.useAutomaticServing()
        XCTAssertEqual(recipe.servingAmount, 1)
        XCTAssertEqual(recipe.servingUnit, "serving")
    }

    func testServingsSetByHandAreNotAutomatic() {
        let ingredients = [weighed(500, "g")]
        XCTAssertFalse(Recipe(name: "Bowl", ingredients: ingredients, servingAmount: 4).hasAutomaticServing)
        XCTAssertFalse(Recipe(name: "Bowl", ingredients: ingredients, servingAmount: 420, servingUnit: "g").hasAutomaticServing)
        XCTAssertFalse(Recipe(name: "Bowl", ingredients: [weighed(1, "cup")], servingAmount: 4).hasAutomaticServing)
    }

    func testChangingRecipeUnitKeepsTheAmountTrue() {
        var recipe = Recipe(name: "Bowl", ingredients: [weighed(20, "oz")], servingAmount: 567, servingUnit: "g")
        recipe.changeServingUnit(to: "oz")
        XCTAssertEqual(recipe.servingAmount, 20, accuracy: 0.001)
        recipe.changeServingUnit(to: "serving")
        XCTAssertEqual(recipe.servingAmount, 1)
        recipe.servingAmount = 4
        recipe.changeServingUnit(to: "piece")
        XCTAssertEqual(recipe.servingAmount, 4)
        recipe.changeServingUnit(to: "g")
        XCTAssertEqual(recipe.servingAmount, 566.99, accuracy: 0.001)
    }

    func testKeyboardOpensOnlyForExactUnits() {
        for unit in ["g", "Grams", "oz", "oz.", "ounces", "ml", "mL", "fl oz", "fl. oz.", "lb", "pounds"] {
            XCTAssertTrue(CanopyUnit(unit).opensKeyboard, unit)
        }
        for unit in ["cup", "cups", "tbsp", "teaspoons", "serving", "slice", "egg", "cookies", ""] {
            XCTAssertFalse(CanopyUnit(unit).opensKeyboard, unit)
        }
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

    func testGenericSearchDropsBrandsAndMatchesLooseWording() {
        func food(_ id: Int, _ name: String, _ calories: Int, brand: String? = nil) -> USDAFoodSearchResult {
            USDAFoodSearchResult(fdcId: id, name: name, brand: brand, calories: calories, nutrientValues: [:], servingAmount: 100, servingUnit: "g", servingDescription: nil)
        }
        let matches = GenericFoodSearch.best([
            food(1, "Chicken thighs", 200, brand: "Tyson"),
            food(2, "Chicken, broilers or fryers, thigh, meat only, raw", 121),
            food(3, "Chicken, broilers or fryers, thigh, meat only, cooked, roasted", 179),
            food(4, "Turkey, thigh, cooked, skin eaten", 182),
            food(5, "Chicken thigh, NS as to cooking method, skin not eaten", 193),
        ], for: .init("Cooked chicken thighs"))
        XCTAssertEqual(matches.map(\.name), ["Chicken thigh, without skin"])
        XCTAssertEqual(CanopyFood(matches[0]).servingUnit, "oz")
        XCTAssertEqual(CanopyPortion(CanopyFood(matches[0])).calories, 219)

        let steaks = [food(6, "Pepper steak", 145), food(7, "Beef, steak, NFS", 229), food(8, "Beef, steak, chuck", 225)]
        XCTAssertEqual(GenericFoodSearch.best(steaks, for: .init("steak")).map(\.name), ["Beef steak"])
        XCTAssertEqual(GenericFoodSearch.best([food(9, "Orange chicken", 262)], for: .init("chicken")), [])
    }
}
