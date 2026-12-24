import XCTest
@testable import Calorie_Tracker

/// Saving up, goals on chosen days, nutrients foods don't list, logging again, and recipes from pages and pictures.
@MainActor
final class CanopyFreshUpdatesTests: XCTestCase {

    // MARK: Saving up

    private let monday = "2026-12-21", friday = "2026-12-25"

    private func plan(_ each: Int, _ days: [String], from today: String? = nil, changing old: SaveUpPlan? = nil) -> SaveUpPlan {
        SaveUpPlan(each: each, for: days, from: today ?? monday, changing: old)
    }

    func testSavingUpIsSpreadOverTheDaysBeforeAndAddsUp() {
        let plan = plan(350, [friday])
        XCTAssertEqual(plan.total, 350)
        XCTAssertEqual(plan.saved.count, 4)
        XCTAssertEqual(plan.change(on: friday), 350)
        XCTAssertEqual(plan.change(on: monday), -88)
        XCTAssertEqual(plan.change(on: "2026-12-26"), 0)
    }

    func testSmallTotalUsesOnlyTheLastDays() {
        XCTAssertEqual(plan(100, [friday]).saved, ["2026-12-23": 50, "2026-12-24": 50])
    }

    func testDaysAfterCoverWhatTheDaysBeforeCannot() {
        let saturday = "2026-12-26", sunday = "2026-12-27"
        let plan = plan(300, [sunday, saturday], from: "2026-12-24")
        XCTAssertEqual(plan.days, [saturday, sunday])
        XCTAssertEqual(plan.saved, [
            "2026-12-24": 100, "2026-12-25": 100, "2026-12-28": 100, "2026-12-29": 100, "2026-12-30": 100, "2026-12-31": 100,
        ])
        XCTAssertEqual(plan.change(on: sunday), 300)
        XCTAssertTrue(plan.isActive(on: "2026-12-31"))
        XCTAssertFalse(plan.isActive(on: "2027-01-01"))
        XCTAssertFalse(plan.hasBegun(on: friday))
        XCTAssertTrue(plan.hasBegun(on: saturday))
    }

    /// Every choice of days, at every amount offered.
    func testEveryPlanAddsUpWithNoDayGivingUpTooMuch() {
        let choices = Array(SaveUpPlan.identifiers(from: monday, count: 8).dropFirst())
        for mask in 1..<128 {
            let days = choices.indices.filter { mask >> $0 & 1 == 1 }.map { choices[$0] }
            let range = SaveUpPlan.range(for: days, from: monday)
            XCTAssertGreaterThanOrEqual(range.lowerBound, 50)
            for each in stride(from: range.lowerBound, through: range.upperBound, by: SaveUpPlan.step) {
                let plan = plan(each, days)
                XCTAssertEqual(plan.each, each)
                XCTAssertEqual(plan.total, each * days.count)
                XCTAssertLessThanOrEqual(plan.saved.values.max() ?? 0, 100)
                XCTAssertTrue(plan.saved.keys.allSatisfy { $0 >= monday && !days.contains($0) })
            }
        }
    }

    func testChangingAPlanKeepsWhatWasSaved() {
        let old = plan(400, [friday]), wednesday = "2026-12-23"
        let new = plan(300, [friday], from: wednesday, changing: old)
        XCTAssertEqual(new.saved["2026-12-21"], 100)
        XCTAssertEqual(new.saved["2026-12-22"], 100)
        XCTAssertEqual(new.total, 300)
        XCTAssertEqual(SaveUpPlan.range(for: [friday], from: wednesday, changing: old).lowerBound, 200)
        XCTAssertEqual(SaveUpPlan.range(for: [friday, "2026-12-26"], from: wednesday, changing: old).lowerBound, 100)
    }

    func testNoDaysIsNoPlan() {
        let none = plan(300, [])
        XCTAssertEqual(none.total, 0)
        XCTAssertFalse(none.isActive(on: monday))
        XCTAssertEqual(SaveUpPlan.range(for: [], from: monday), 0...0)
    }

    func testPlanSurvivesStorageAndOldPlansStillOpen() throws {
        let plan = plan(300, [friday, "2026-12-26"])
        XCTAssertEqual(SaveUpPlan(data: String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)), plan)
        XCTAssertNil(SaveUpPlan(data: ""))
        let old = SaveUpPlan(data: #"{"day":"2026-12-25","saved":{"2026-12-23":100,"2026-12-24":100}}"#)
        XCTAssertEqual(old, SaveUpPlan(days: [friday], saved: ["2026-12-23": 100, "2026-12-24": 100]))
        XCTAssertEqual(old?.change(on: friday), 200)
        XCTAssertEqual(old?.isActive(on: "2026-12-26"), false)
    }

    private func settings(_ change: (inout CalorieModelEngine.GoalSettings) -> Void) -> CalorieModelEngine.GoalSettings {
        var settings = CalorieModelEngine.GoalSettings(
            planningMode: .calorieBased, goalType: .deficit, deficitCalories: 500, surplusCalories: 300,
            fixedGoalCalories: 2000, weightGoalTDEE: 2500, weightGoalCalories: 2000
        )
        change(&settings)
        return settings
    }

    func testGoalFollowsThePlanAndTheChosenDays() {
        let plan = plan(400, [friday])
        let saving = settings { $0.saveUp = plan }
        var balance = CalorieBalanceState.default
        balance.isEnabled = false
        XCTAssertEqual(saving.goal(burned: 2500, on: monday, balance: balance), 1900)
        XCTAssertEqual(saving.goal(burned: 2500, on: friday, balance: balance), 2400)
        XCTAssertEqual(saving.goal(burned: 2500, on: "2026-12-26", balance: balance), 2000)

        // Friday only.
        let someDays = settings { $0.weekendCalories = 0; $0.weekendDays = 0b0100000 }
        XCTAssertEqual(someDays.goal(burned: 2500, on: friday, balance: balance), 2500)
        XCTAssertEqual(someDays.goal(burned: 2500, on: "2026-12-26", balance: balance), 2000)
        // Without a choice, it's still weekends.
        let weekends = settings { $0.weekendCalories = 0 }
        XCTAssertEqual(weekends.goal(burned: 2500, on: friday, balance: balance), 2000)
        XCTAssertEqual(weekends.goal(burned: 2500, on: "2026-12-26", balance: balance), 2500)
        XCTAssertEqual(weekends.goal(burned: 2500, on: "2026-12-27", balance: balance), 2500)
    }

    func testDayTitles() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        XCTAssertEqual(GoalDays.title(GoalDays.weekend, calendar: calendar), "Weekends")
        XCTAssertEqual(GoalDays.title(0b0111110, calendar: calendar), "Weekdays")
        XCTAssertEqual(GoalDays.title(0b0100000, calendar: calendar), "Friday")
        XCTAssertEqual(GoalDays.toggled(GoalDays.weekend, 6), 0b1100001)
    }

    // MARK: Missing nutrients

    private let sodium = NutrientCatalog.definition(for: "mg_sodium")

    private func entry(_ name: String, _ calories: Int, _ nutrients: [String: Int], recipe: Recipe? = nil) -> MealEntry {
        MealEntry(
            id: UUID(), name: name, calories: calories, nutrientValues: nutrients, servingAmount: 1, servingUnit: "bowl",
            loggedRecipe: recipe, createdAt: Date(), mealGroup: .lunch
        )
    }

    private func sources(_ entries: [MealEntry]) -> CanopyNutrientSources {
        CanopyNutrientSources(sodium, goal: 2300, entries: entries) { $0.nutrientValues["mg_sodium"] ?? 0 }
    }

    func testFoodsWithoutTheNutrientAreMissingButZeroIsNot() {
        let result = sources([entry("Soup", 200, ["mg_sodium": 800]), entry("Rice", 210, [:]), entry("rice", 210, [:]), entry("Apple", 90, ["mg_sodium": 0])])
        XCTAssertEqual(result.missing.map(\.name), ["Rice"])
        XCTAssertEqual(result.missing[0].places.count, 2)
        XCTAssertEqual(result.missing[0].calories, 420)
        XCTAssertEqual(result.total, 800)
        XCTAssertFalse(result.isEstimate)
    }

    func testWaterIsNotMissingProteinButCanBeMissingSodium() {
        let water = entry("Sparkling water", 0, [:])
        let protein = CanopyNutrientSources(NutrientCatalog.definition(for: "g_protein"), goal: 150, entries: [water]) { _ in 0 }
        XCTAssertTrue(protein.missing.isEmpty)
        XCTAssertEqual(sources([water]).missing.count, 1)
    }

    private func bowl() -> Recipe {
        Recipe(name: "Bowl", ingredients: [
            RecipeIngredient(name: "Beef", baseCalories: 200, baseNutrients: ["mg_sodium": 70], baseServingAmount: 4, servingUnit: "oz", logMultiplier: 0.5),
            RecipeIngredient(name: "Salsa", baseCalories: 20, baseNutrients: [:], baseServingAmount: 2, servingUnit: "tbsp", logMultiplier: 0.5),
        ])
    }

    func testRecipeIsMissingItByIngredientAndTakesTheNumber() throws {
        let recipe = bowl()
        let logged = entry("Bowl", 110, recipe.totalNutrients, recipe: recipe)
        let missing = try XCTUnwrap(sources([logged]).missing.first)
        XCTAssertEqual(missing.name, "Salsa")
        XCTAssertEqual(missing.detail, "In Bowl")

        let place = missing.places[0]
        let filled = logged.adding(100, of: "mg_sodium", isEstimate: true, to: place.ingredient)
        XCTAssertEqual(filled.nutrientValues["mg_sodium"], 135)
        // For the full amount, so it's right however much is eaten next time.
        XCTAssertEqual(filled.loggedRecipe?.ingredients[1].baseNutrients["mg_sodium"], 200)
        XCTAssertTrue(sources([filled]).missing.isEmpty)
        XCTAssertTrue(sources([filled]).isEstimate)
        XCTAssertEqual(filled.calories, logged.calories)
    }

    func testEstimateIsMarkedUntilTheRealNumberIsTyped() throws {
        let rice = entry("Rice", 210, ["g_protein": 4])
        let estimated = rice.adding(5, of: "mg_sodium", isEstimate: true)
        XCTAssertTrue(sources([estimated]).isEstimate)
        XCTAssertEqual(sources([estimated]).spokenTotal, "about 5")
        let stored = try JSONDecoder().decode(MealEntry.self, from: JSONEncoder().encode(estimated))
        XCTAssertEqual(stored.estimatedNutrients, ["mg_sodium"])
        XCTAssertEqual(CanopyFood(stored).estimatedNutrients, ["mg_sodium"])
        let typed = estimated.adding(8, of: "mg_sodium", isEstimate: false)
        XCTAssertFalse(sources([typed]).isEstimate)
        XCTAssertEqual(typed.nutrientValues, ["g_protein": 4, "mg_sodium": 8])
    }

    func testEstimatesAreMatchedToFoods() {
        let foods = sources([entry("Rice", 200, [:]), entry("Soup", 100, [:])]).missing
        let inOrder = CanopyNutrientFiller.amounts(from: [("Rice", 200, 5), ("Soup", 50, 400)], for: foods)
        XCTAssertEqual(inOrder.map(\.amount), [5, 800], "Half the calories is half the soup.")
        // One left out, so they are matched by name; one without a number is skipped.
        let partial = CanopyNutrientFiller.amounts(from: [("soup", 100, 700)], for: foods)
        XCTAssertEqual(partial.map(\.food.name), ["Soup"])
        XCTAssertTrue(CanopyNutrientFiller.amounts(from: [("Rice", 200, nil), ("Soup", 100, nil)], for: foods).isEmpty)
    }

    // MARK: Log again

    func testLoggingAgainScalesFoodAndRecipes() {
        var half = CanopyPortion(CanopyFood(entry("Rice", 210, ["g_protein": 4])))
        XCTAssertEqual(half.calories, 210)
        half.amount = 0.5
        XCTAssertEqual(half.calories, 105)

        let recipe = bowl()
        var portion = CanopyPortion(CanopyFood(entry("Bowl", 110, recipe.totalNutrients, recipe: recipe)))
        XCTAssertEqual(portion.calories, recipe.totalCalories)
        portion.amount *= 2
        XCTAssertEqual(portion.recipe?.totalCalories, 220)
    }

    // MARK: Recipes

    func testRecipeResultBecomesARecipe() throws {
        let json = #"""
        {"mode":"recipe","items":[],"recipe":{"name":"Chili","servings":6,"ingredients":[
          {"name":"Ground beef","amount":2,"unit":"lb","calories":1600,"nutrients":{"g_protein":180}},
          {"name":"Beans","amount":1,"unit":"can","calories":380,"nutrients":{"g_protein":24}}]}}
        """#
        let result = try JSONDecoder().decode(AIFoodPhotoAnalysisResult.self, from: Data(json.utf8))
        let recipe = try XCTUnwrap(result.recipe).recipe
        XCTAssertEqual(recipe.name, "Chili")
        XCTAssertEqual(recipe.totalCalories, 1980)
        XCTAssertEqual(recipe.servingAmount, 6)
        XCTAssertEqual(recipe.servingUnit, "serving")
        XCTAssertEqual(CanopyPortion(CanopyFood(recipe), amount: 1).calories, 330)
    }

    func testRecipeWithoutServingsUsesItsWeight() throws {
        let json = #"{"recipe":{"name":"Oats","ingredients":[{"name":"Oats","amount":80,"unit":"g","calories":300,"nutrients":{}}]}}"#
        let recipe = try JSONDecoder().decode(ImportedRecipe.Response.self, from: Data(json.utf8)).recipe.recipe
        XCTAssertEqual(recipe.servingUnit, "g")
        XCTAssertEqual(recipe.servingAmount, 80)
    }

    func testPageDescribingItsRecipeIsReadFromThat() throws {
        let html = #"""
        <html><head><title>Best Chili</title><script type="application/ld+json">
        {"@graph":[{"@type":"WebPage"},{"@type":["Recipe"],"name":"Best Chili &amp; Beans","recipeYield":["6","6 servings"],
        "nutrition":{"calories":"330 kcal"},"recipeIngredient":["2 lb ground beef","&frac12; cup onion"]}]}
        </script></head><body><p>My story</p></body></html>
        """#
        XCTAssertEqual(try XCTUnwrap(RecipePage(html: html)).text, """
        Best Chili & Beans
        Makes: 6 servings
        Calories per serving: 330 kcal
        Ingredients:
        - 2 lb ground beef
        - ½ cup onion
        """)
    }

    func testPlainPageIsCutAroundItsIngredients() throws {
        let story = String(repeating: "<p>Long story about this soup.</p>", count: 2_000)
        let html = "<title>Soup</title><style>p{}</style>\(story)<h2>Ingredients</h2><ul><li>1 cup lentils</li><li>&#189; onion</li></ul>\(story)"
        let text = try XCTUnwrap(RecipePage(html: html)).text
        XCTAssertLessThanOrEqual(text.count, RecipePage.maxLength)
        XCTAssertTrue(text.hasPrefix("Soup\n"))
        XCTAssertTrue(text.contains("1 cup lentils\n½ onion"))
        XCTAssertFalse(text.contains("p{}"))
        XCTAssertNil(RecipePage(html: "<html><body>Loading</body></html>"))
    }

    func testOnlyABareWebLinkIsALink() {
        XCTAssertNotNil(RecipePage.link(in: " https://example.com/chili\n"))
        XCTAssertNil(RecipePage.link(in: "2 slices https://example.com/pizza"))
        XCTAssertNil(RecipePage.link(in: "file:///etc/hosts"))
        XCTAssertNil(RecipePage.link(in: "banana"))
    }

    func testRecipeScreenshotsAreToldFromLabels() {
        XCTAssertTrue(NutritionTextScorer.looksLikeRecipe("Ingredients\n2 cups flour\n1 tbsp sugar\n½ tsp salt\n2 eggs"))
        XCTAssertFalse(NutritionTextScorer.looksLikeRecipe("Nutrition Facts\nServing size 30 g\nProtein 5 g\nINGREDIENTS: OATS, SUGAR, SALT"))
        XCTAssertFalse(NutritionTextScorer.looksLikeRecipe("Chicken 6 oz 280 cal, rice 1 cup 200 cal, total 480"))
    }
}
