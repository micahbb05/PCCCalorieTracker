import XCTest
@testable import Calorie_Tracker

/// Canopy writes the same records as the original interface, so amounts and formats must match.
@MainActor
final class CanopyFoodTests: XCTestCase {
    func testDescribeWaitsForSparseResultsAndFreeAccess() {
        XCTAssertTrue(CanopyAISearch.shouldPreview("rice bowl", matches: 2, exact: false, left: 1))
        XCTAssertFalse(CanopyAISearch.shouldPreview("rice bowl", matches: 3, exact: false, left: 5))
        XCTAssertFalse(CanopyAISearch.shouldPreview("rice bowl", matches: 1, exact: true, left: 5))
        XCTAssertFalse(CanopyAISearch.shouldPreview("rice bowl", matches: 0, exact: false, left: 0))
        XCTAssertFalse(CanopyAISearch.shouldPreview("ri", matches: 0, exact: false, left: 5))
        XCTAssertFalse(CanopyAISearch.shouldPreview("rice bowl", matches: 0, exact: false, left: nil))
    }

    func testDescribeReceiptSurvivesSavingAndPortionChanges() throws {
        let saved = QuickAddFood(id: UUID(), name: "Toast", calories: 90, nutrientValues: [:],
            servingAmount: 1, servingUnit: "slice", createdAt: Date(), describeIDs: ["receipt"])
        let restored = try JSONDecoder().decode(QuickAddFood.self, from: JSONEncoder().encode(saved))
        let portion = CanopyPortion(CanopyFood(restored), amount: 2)
        let recipe = Recipe(name: "Breakfast", portions: [portion])
        XCTAssertEqual(CanopyFood(recipe).describeIDs, ["receipt"])
        XCTAssertTrue(CanopyFood(saved.withLastUsedAt(Date())).describeIDs.isEmpty)
    }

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

    /// Logs a portion the way the app does, then reads it back from storage.
    private func logged(_ portion: CanopyPortion) throws -> MealEntry {
        let entry = MealEntry(
            id: UUID(), name: portion.food.name, calories: portion.calories, nutrientValues: portion.nutrients,
            servingAmount: portion.amount, servingUnit: portion.food.servingUnit, createdAt: Date(timeIntervalSince1970: 1_000),
            mealGroup: .lunch, timeZoneOffset: 0, exactNutrition: portion.exactNutrition
        )
        let decoded = try JSONDecoder().decode(MealEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(decoded, entry)
        return decoded
    }

    func testChangingAnAmountAndBackLeavesTheFoodUnchanged() throws {
        let sandwich = CanopyFood(name: "Turkey sandwich", calories: 2_795, nutrients: ["g_protein": 182, "g_fat": 119, "mg_sodium": 0], servingAmount: 6.5, servingUnit: "sandwich", origin: .logged(nil))
        let original = try logged(CanopyPortion(sandwich))
        XCTAssertNil(original.exactNutrition)
        var entry = original
        for amount in [0.25, 3, 0.01, 7.33, 1, 6.5] { entry = try logged(CanopyPortion(CanopyFood(entry), amount: amount)) }
        XCTAssertEqual(entry.calories, 2_795)
        XCTAssertEqual(entry.nutrientValues, original.nutrientValues)
    }

    func testExactNumbersThatDisagreeWithTheEntryAreNotKept() {
        XCTAssertNil(ExactNutrition(calories: 107.5, nutrients: [:], roundedCalories: 200, roundedNutrients: [:]))
        XCTAssertNil(ExactNutrition(calories: 107.5, nutrients: ["g_fat": 4.6], roundedCalories: 108, roundedNutrients: ["g_fat": 9]))
        XCTAssertNil(ExactNutrition(calories: .infinity, nutrients: [:], roundedCalories: 1, roundedNutrients: [:]))
        XCTAssertEqual(ExactNutrition(calories: 107.5, nutrients: ["g_fat": 4.6, "g_carbs": 2], roundedCalories: 108, roundedNutrients: ["g_fat": 5, "g_carbs": 2])?.nutrients, ["g_fat": 4.6])
    }

    private let pantry = [
        "Banana", "Chicken breast", "Greek yogurt", "Scrambled eggs", "Peanut butter", "Protein bar", "Broccoli", "Steamed rice",
        "Mac & cheese", "Reese's cups", "Strawberry smoothie", "Turkey sandwich", "Beer", "Corn tortilla", "Kitchen sink cookie",
        "Mozzarella stick", "Caesar salad", "Oatmeal", "Bread", "Zucchini", "Fried egg", "Orange", "Chipotle bowl", "Shaved steak",
    ]

    private func search(_ query: String) -> [String] {
        let foods = pantry.map {
            CanopyFood(name: $0, source: "Saved", calories: 1, nutrients: [:], servingAmount: 1, servingUnit: nil, origin: .logged(nil))
        }
        return CanopyFoodLibrary.matches(foods, query: query).map(\.name)
    }

    func testSearchForgivesTypos() {
        let typos = [
            "bananna": "Banana", "banan": "Banana", "hicken": "Chicken breast", "chiken": "Chicken breast", "chickn brest": "Chicken breast", "yougurt": "Greek yogurt",
            "yogrt": "Greek yogurt", "brocolli": "Broccoli", "sandwhich": "Turkey sandwich", "tukrey": "Turkey sandwich", "mozarella": "Mozzarella stick",
            "ceasar": "Caesar salad", "oatmeel": "Oatmeal", "bred": "Bread", "zuchinni": "Zucchini", "strawbery smoothy": "Strawberry smoothie",
            "protien bar": "Protein bar", "penut buter": "Peanut butter", "tortila": "Corn tortilla",
        ]
        for (typed, food) in typos { XCTAssertEqual(search(typed).first, food, typed) }
    }

    func testSearchForgivesSpacesPluralsAndSmallWords() {
        XCTAssertEqual(search("proteinbar"), ["Protein bar"])
        XCTAssertEqual(search("pea nut butter"), ["Peanut butter"])
        XCTAssertEqual(search("reeses"), ["Reese's cups"])
        XCTAssertEqual(search("Reese\u{2019}s"), ["Reese's cups"])
        XCTAssertEqual(search("mac and cheese"), ["Mac & cheese"])
        XCTAssertEqual(search("eggs"), ["Scrambled eggs", "Fried egg"])
        XCTAssertEqual(search("strawberries"), ["Strawberry smoothie"])
        XCTAssertEqual(search("oranges"), ["Orange"])
    }

    func testSearchDoesNotGuessWildly() {
        for query in ["beef", "corm", "pizza", "salmon", "xyz", "12345", "shrimp", "and"] { XCTAssertEqual(search(query), [], query) }
        XCTAssertEqual(search("chicken"), ["Chicken breast"])
        XCTAssertEqual(search("steak"), ["Shaved steak"])
        XCTAssertEqual(search("chips"), [])
        // Every one of these came from your saved foods, which must not make "shaved" find them all.
        XCTAssertEqual(search("shaved"), ["Shaved steak"])
        XCTAssertEqual(search(" "), [])
    }

    func testExactSpellingComesBeforeATypo() {
        let foods = ["Chiken soup", "Chicken salad", "Chicken"].map {
            CanopyFood(name: $0, calories: 1, nutrients: [:], servingAmount: 1, servingUnit: nil, origin: .logged(nil))
        }
        XCTAssertEqual(CanopyFoodLibrary.matches(foods, query: "chicken").map(\.name), ["Chicken", "Chicken salad", "Chiken soup"])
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
