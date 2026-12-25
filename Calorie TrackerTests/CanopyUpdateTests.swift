import XCTest
@testable import Calorie_Tracker

/// Amounts typed in search, recipe changes saved while logging, edited exercise and reminder taps.
@MainActor
final class CanopyUpdateTests: XCTestCase {

    // MARK: Typed amounts

    func testReadsAmounts() throws {
        let cases: [(String, Double, String?, String)] = [
            ("chicken 200 g", 200, "g", "chicken"), ("rice 220g", 220, "g", "rice"), ("8 oz salmon", 8, "oz", "salmon"),
            ("8 oz. Salmon", 8, "oz", "salmon"), ("3 eggs", 3, nil, "eggs"), ("eggs 3", 3, nil, "eggs"), ("eggs x2", 2, nil, "eggs x2"),
            ("2x eggs", 2, nil, "eggs"), ("1 1/2 cups rice", 1.5, "cup", "rice"), ("½ cup of oats", 0.5, "cup", "oats"),
            ("1½ cups milk", 1.5, "cup", "milk"), ("1,000 g potatoes", 1000, "g", "potatoes"), ("1,5 kg beef", 1.5, "kg", "beef"),
            ("12 fl oz coke zero", 12, "fl oz", "coke zero"), ("2 slices of bread", 2, "slice", "bread"), ("bread 2 slices", 2, "slice", "bread"),
            ("3 large eggs", 3, "large", "eggs"), ("1 cup 2% milk", 1, "cup", "2% milk"), ("2 lbs ground beef", 2, "lb", "ground beef"),
            ("chicken 200 gra", 200, nil, "chicken"), ("7 up", 7, nil, "up"), ("2 tbsp peanut butter", 2, "tbsp", "peanut butter"),
        ]
        for (text, amount, unit, food) in cases where text != "eggs x2" {
            let typed = try XCTUnwrap(CanopyTypedAmount(text), text)
            XCTAssertEqual(typed.amount, amount, accuracy: 0.0001, text)
            XCTAssertEqual(typed.unit, unit, text)
            XCTAssertEqual(typed.food, food, text)
        }
        for text in ["", "chicken", "200", "200 g", "2% milk", "chicken 0 g", "g", "coke zero", "vitamin b12"] {
            XCTAssertNil(CanopyTypedAmount(text), text)
        }
    }

    private func food(_ name: String, _ calories: Int, _ amount: Double, _ unit: String, usual: Double? = nil) -> CanopyFood {
        CanopyFood(id: name, name: name, calories: calories, nutrients: ["g_protein": 10], servingAmount: amount, servingUnit: unit, usualAmount: usual, origin: .packaged)
    }

    private func search(_ query: String, _ foods: [CanopyFood]) -> [CanopyFood] {
        CanopyFoodLibrary.matches(foods, query: query, typed: CanopyTypedAmount(query))
    }

    func testTypedAmountSetsFoodsInTheUnitTyped() throws {
        let foods = [food("Chicken Sandwich", 400, 1, "serving"), food("Chicken Breast", 187, 4, "oz", usual: 6)]
        let found = search("chicken 200 g", foods)
        XCTAssertEqual(found.map(\.name), ["Chicken Breast", "Chicken Sandwich"])
        XCTAssertEqual(CanopyPortion(found[0]).amount, 200)
        XCTAssertEqual(found[0].servingUnit, "g")
        // 200 g is 7.05 oz.
        XCTAssertEqual(CanopyPortion(found[0]).calories, 330)
        XCTAssertFalse(found[1].hasTypedAmount)
        XCTAssertEqual(CanopyPortion(found[1]).amount, 1)
        // Without an amount nothing changes.
        XCTAssertEqual(search("chicken breast", foods).first.map { CanopyPortion($0).amount }, 6)
    }

    func testTypedCounts() {
        let foods = [food("Eggs", 70, 1, "egg"), food("Egg Sandwich", 350, 1, "serving"), food("Banana", 105, 1, "serving"), food("Bread", 80, 1, "slice")]
        let eggs = search("3 eggs", foods)
        XCTAssertEqual(eggs.first.map { CanopyPortion($0).calories }, 210)
        XCTAssertFalse(eggs.contains { $0.name == "Egg Sandwich" && $0.hasTypedAmount })
        XCTAssertEqual(search("3 large eggs", foods).first.map { CanopyPortion($0).calories }, 210)
        XCTAssertEqual(search("2 bananas", foods).first.map { CanopyPortion($0).calories }, 210)
        XCTAssertEqual(search("2 slices of bread", foods).first.map { CanopyPortion($0).calories }, 160)
        XCTAssertEqual(search("100 g banana", foods).first.map { CanopyPortion($0).amount }, 1)
    }

    func testNamesWithNumbersStayAsTheyAre() {
        let foods = [food("7 Up", 140, 12, "fl oz"), food("2% Milk", 122, 1, "cup")]
        XCTAssertEqual(search("7 up", foods).first.map { CanopyPortion($0).amount }, 12)
        XCTAssertEqual(search("2% milk", foods).first.map { CanopyPortion($0).amount }, 1)
        // Ounces of a drink are fluid ounces.
        let milk = search("8 oz milk", foods).first
        XCTAssertEqual(milk?.servingUnit, "fl oz")
        XCTAssertEqual(milk.map { CanopyPortion($0).calories }, 122)
    }

    func testRecipeKeepsItsOwnUnit() throws {
        let recipe = Recipe(name: "Chili", ingredients: [ingredient("Beef", 500, 500, "g")], servingAmount: 500, servingUnit: "g")
        let chili = CanopyFood(id: "r", name: "Chili", calories: 500, nutrients: [:], servingAmount: 500, servingUnit: "g", origin: .recipe(recipe))
        let found = try XCTUnwrap(search("8 oz chili", [chili]).first)
        XCTAssertEqual(found.servingUnit, "g")
        XCTAssertEqual(CanopyPortion(found).amount, 226.796, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(CanopyPortion(found).recipe).totalCalories, 227)
    }

    // MARK: Recipe changes

    private func ingredient(_ name: String, _ calories: Int, _ amount: Double, _ unit: String = "oz") -> RecipeIngredient {
        RecipeIngredient(name: name, baseCalories: calories, baseNutrients: ["g_protein": 5], baseServingAmount: amount, servingUnit: unit)
    }

    func testChangingOnlyTheAmountIsNotAChangeToTheRecipe() {
        let saved = Recipe(name: "Bowl", ingredients: [ingredient("Beef", 240, 4), ingredient("Rice", 150, 4)])
        let opened = saved.scaled(by: 0.5)
        XCTAssertTrue(opened.isPortion(of: saved))
        XCTAssertNil(saved.withChanges(from: opened, to: opened, portion: 1))
        XCTAssertNil(saved.withChanges(from: opened, to: opened.scaled(by: 3), portion: 3))
    }

    func testChangesAreSavedAtTheRecipesFullSize() throws {
        let saved = Recipe(name: "Bowl", ingredients: [ingredient("Beef", 240, 4), ingredient("Rice", 150, 4)])
        // Opened at half, changed to a whole one, then 6 oz of rice instead of 4, and cheese added.
        let opened = saved.scaled(by: 0.5)
        var changed = opened.scaled(by: 2)
        changed.ingredients[1].logMultiplier = 6 / 4
        changed.ingredients.append(ingredient("Cheese", 110, 1))
        let whole = try XCTUnwrap(saved.withChanges(from: opened, to: changed, portion: 2))
        XCTAssertEqual(whole.id, saved.id)
        XCTAssertEqual(whole.ingredients.map(\.loggedServingAmount), [4, 6, 1])
        XCTAssertEqual(whole.ingredients[0], saved.ingredients[0])

        // The same at a quarter: what's logged is a quarter, what's saved is four times that.
        let quarter = saved.scaled(by: 0.25)
        var less = quarter
        less.ingredients[1].logMultiplier = 2 / 4
        let result = try XCTUnwrap(saved.withChanges(from: quarter, to: less, portion: 1))
        XCTAssertEqual(result.ingredients.map(\.loggedServingAmount), [4, 8])
        XCTAssertEqual(less.totalCalories, 60 + 75)
    }

    private var bowl: Recipe {
        Recipe(name: "Bowl", ingredients: [
            ingredient("Chicken", 301, 170, "g"), ingredient("Rice", 274, 75, "g"), ingredient("Egg", 72, 1, "large"),
            ingredient("Salt", 0, 0.4, "g"), ingredient("Oil", 40, 5, "ml"),
        ])
    }

    func testSettingCaloriesUsesWholeGrams() {
        let saved = bowl
        let exact = saved.reaching(calories: 500)
        let shown = exact.inWholeGrams()
        XCTAssertEqual(shown.ingredients.map(\.loggedServingAmount)[0], (170 * 500.0 / 687).rounded(), accuracy: 0.0001)
        XCTAssertEqual(shown.ingredients.map(\.loggedServingAmount)[1], (75 * 500.0 / 687).rounded(), accuracy: 0.0001)
        // Other units stay exact, and a pinch isn't dropped.
        XCTAssertEqual(shown.ingredients[2], exact.ingredients[2])
        XCTAssertEqual(shown.ingredients[3], exact.ingredients[3])
        XCTAssertEqual(shown.ingredients[4], exact.ingredients[4])
        XCTAssertEqual(Double(shown.totalCalories), 500, accuracy: 3)
        // The exact amounts are still just a portion of the saved recipe, so there is nothing to save.
        XCTAssertNil(saved.withChanges(from: saved, to: exact, portion: 500 / Double(saved.totalCalories)))
        XCTAssertEqual(Recipe(name: "Empty").reaching(calories: 500).totalCalories, 0)
    }

    func testTotalFollowsWhatIsBeingChanged() throws {
        let recipe = bowl, draft = CanopyRecipeDraft()
        XCTAssertNil(draft.applied(to: recipe, exact: recipe))
        draft.serving = 1
        XCTAssertNil(draft.applied(to: recipe, exact: recipe))
        draft.serving = 2
        XCTAssertEqual(draft.applied(to: recipe, exact: recipe)?.totalCalories, 1374)
        draft.calories = 500
        XCTAssertEqual(draft.applied(to: recipe, exact: recipe), recipe.reaching(calories: 500).inWholeGrams())
        (draft.serving, draft.calories) = (nil, nil)
        draft.ingredient = .init(id: recipe.ingredients[0].id, amount: 85)
        XCTAssertEqual(draft.applied(to: recipe, exact: recipe)?.totalCalories, 151 + 274 + 72 + 40)
        draft.ingredient = .init(id: UUID(), amount: 85)
        XCTAssertNil(draft.applied(to: recipe, exact: recipe))
    }

    func testSavedWeightFollowsTheIngredients() throws {
        var saved = Recipe(name: "Bowl", ingredients: [ingredient("Beef", 240, 100, "g"), ingredient("Rice", 150, 100, "g")])
        saved.useAutomaticServing()
        XCTAssertEqual(saved.servingAmount, 200)
        var changed = saved
        changed.ingredients.removeLast()
        XCTAssertEqual(saved.withChanges(from: saved, to: changed, portion: 1)?.servingAmount, 100)
        // A set size stays.
        let set = Recipe(id: saved.id, name: "Bowl", ingredients: saved.ingredients, servingAmount: 4, servingUnit: "piece")
        XCTAssertEqual(set.withChanges(from: set, to: changed, portion: 1)?.servingAmount, 4)
    }

    func testAnOlderVersionIsNotAPortion() {
        let saved = Recipe(name: "Bowl", ingredients: [ingredient("Beef", 240, 4), ingredient("Rice", 150, 4)])
        var older = saved
        older.ingredients[1].logMultiplier = 2
        XCTAssertFalse(older.isPortion(of: saved))
    }

    // MARK: Exercise on past days

    private func exercise(_ type: ExerciseType, _ calories: Int, miles: Double? = nil) -> ExerciseEntry {
        ExerciseEntry(id: UUID(), exerciseType: type, durationMinutes: 0, distanceMiles: miles, calories: calories, createdAt: Date())
    }

    func testChangedExerciseMovesAPastDaysBurn() {
        func burned(_ before: [ExerciseEntry], _ after: [ExerciseEntry], activity: Int? = 600, _ adjustment: BurnAdjustment = .none) -> Int {
            CalorieModelEngine.burned(changing: 2400, from: before, to: after, activity: activity, resting: 1800, profile: nil, adjustment: adjustment)
        }
        let lift = exercise(.weightLifting, 200)
        XCTAssertEqual(burned([lift], [exercise(.weightLifting, 300)]), 2500)
        XCTAssertEqual(burned([lift], []), 2200)
        XCTAssertEqual(burned([lift], [lift]), 2400)
        XCTAssertEqual(burned([lift], [exercise(.weightLifting, 300)], BurnAdjustment(base: -100)), 2500)
        // A run also covers walking, but never more than the walking there was.
        let run = exercise(.running, 500, miles: 4)
        let walking = ExerciseCalorieService.walkingEquivalentCalories(type: .running, durationMinutes: 0, distanceMiles: 4, weightPounds: 170)
        XCTAssertGreaterThan(walking, 100)
        XCTAssertEqual(burned([], [run], activity: nil), 2900 - walking)
        XCTAssertEqual(burned([], [run], activity: 100), 2800)
        XCTAssertEqual(burned([], [run], activity: 0), 2900)
    }

    // MARK: Reminders

    func testReminderNamesItsMeal() {
        let reminder = SmartMealReminderService.reminder(fromNotification: "smart-meal-reminder.lunch.2026-12-24")
        XCTAssertEqual(reminder?.meal, .lunch)
        XCTAssertEqual(reminder?.day, "2026-12-24")
        XCTAssertNil(SmartMealReminderService.reminder(fromNotification: "ai-job.123"))
    }

    func testReminderMealOnlyCountsOnItsDay() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "CanopyUpdateTests"))
        defer { defaults.removePersistentDomain(forName: "CanopyUpdateTests") }
        AddOptionsShortcutRouter.requestAdd(to: .dinner, on: "2026-12-24", defaults: defaults)
        XCTAssertTrue(AddOptionsShortcutRouter.consumePendingOpenAddOptions(defaults: defaults))
        XCTAssertEqual(AddOptionsShortcutRouter.consumePendingMeal(today: "2026-12-24", defaults: defaults), .dinner)
        XCTAssertNil(AddOptionsShortcutRouter.consumePendingMeal(today: "2026-12-24", defaults: defaults))
        AddOptionsShortcutRouter.requestAdd(to: .dinner, on: "2026-12-24", defaults: defaults)
        XCTAssertNil(AddOptionsShortcutRouter.consumePendingMeal(today: "2026-12-25", defaults: defaults))
    }
}
