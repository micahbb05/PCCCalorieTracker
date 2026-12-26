import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyDailyUpdatesTests: XCTestCase {
    private let first = "2026-12-24", last = "2026-12-30", after = "2026-12-31"

    // MARK: - Take a break

    private func settings(_ change: (inout CalorieModelEngine.GoalSettings) -> Void = { _ in }) -> CalorieModelEngine.GoalSettings {
        var settings = CalorieModelEngine.GoalSettings(
            planningMode: .calorieBased, goalType: .deficit, deficitCalories: 400, surplusCalories: 300,
            fixedGoalCalories: 2000, weightGoalTDEE: 2500, weightGoalCalories: 2000
        )
        settings.breakPlan = BreakPlan(firstDay: first, lastDay: last)
        change(&settings)
        return settings
    }

    private func balance(_ remaining: Int) -> CalorieBalanceState {
        var balance = CalorieBalanceState.default
        balance.isEnabled = true
        balance.remainingBalanceCalories = remaining
        return balance
    }

    func testABreakIsWhatYouBurnAndTheGoalReturnsAfter() {
        let plan = settings()
        XCTAssertEqual(plan.goal(burned: 2600, on: first, balance: balance(700)), 2600)
        XCTAssertEqual(plan.goal(burned: 2600, on: last, balance: balance(700)), 2600)
        XCTAssertEqual(plan.goal(burned: 2600, on: after, balance: balance(0)), 2200)
        XCTAssertEqual(plan.goalType(on: first), .surplus)
        XCTAssertEqual(plan.goalType(on: after), .deficit)
        XCTAssertEqual(plan.plannedAmount(on: first), 0)

        let weighIns = settings { $0.planningMode = .weightGoal }
        XCTAssertEqual(weighIns.goal(burned: 2500, on: first, balance: balance(700)), 2500)
        XCTAssertEqual(weighIns.goal(burned: 2500, on: after, balance: balance(0)), 2000)

        let fixed = settings { $0.goalType = .fixed }
        XCTAssertEqual(fixed.goal(burned: 2600, on: first, balance: balance(0)), 2000)
    }

    func testABreakLeavesTheBalanceAlone() {
        var state = balance(700)
        XCTAssertTrue(state.applyCompletedDay(first, consumed: 4000, goal: 2600, burned: 2600, isCutting: false, isPaused: true))
        XCTAssertEqual(state.remainingBalanceCalories, 700)
        XCTAssertFalse(state.applyCompletedDay(first, consumed: 4000, goal: 2600, burned: 2600, isCutting: true))
        state.recountLastDay(first, consumed: 1000, goal: 2600, burned: 2600, isCutting: false, isPaused: true)
        XCTAssertEqual(state.remainingBalanceCalories, 700)
    }

    func testTheWordingIncludesTheLastDay() {
        let day = BreakPlan(firstDay: first, lastDay: first)
        XCTAssertEqual(day.startTitle, "Take a break today")
        XCTAssertEqual(day.summary(on: first), "Today only")
        XCTAssertEqual(day.note(on: first), "On a break today")
        let shown = CanopyBreakPage.day(last)
        XCTAssertEqual(plan.startTitle, "Take a break through \(shown)")
        XCTAssertEqual(plan.summary(on: first), "Through \(shown)")
        XCTAssertEqual(plan.note(on: first), "On a break through \(CanopyBreakPage.day(last, weekday: true))")
        XCTAssertEqual(plan.summary(on: last), "Last day")
        XCTAssertEqual(plan.note(on: last), "Last day of your break")
    }

    // MARK: - Eating over on a break

    private let plan = BreakPlan(firstDay: "2026-12-24", lastDay: "2026-12-30")

    private func ended(_ remaining: Int = 0, over: Int) -> CalorieBalanceState {
        var state = balance(remaining)
        state.lastObservedDayIdentifier = last
        state.settleBreak(plan, over: over, today: after)
        return state
    }

    func testOnlyWhatIsPastTheAllowanceIsAdded() {
        XCTAssertEqual(plan.allowance, 1_400)
        XCTAssertEqual(ended(over: 2_000).remainingBalanceCalories, 600)
        XCTAssertEqual(ended(300, over: 2_000).remainingBalanceCalories, 900)
        XCTAssertEqual(ended(300, over: 1_400).remainingBalanceCalories, 300)
        XCTAssertEqual(ended(300, over: -5_000).remainingBalanceCalories, 300)
    }

    func testABreakAddsNothingUntilItEndsAndThenOnlyOnce() {
        var state = balance(0)
        state.lastObservedDayIdentifier = "2026-12-29"
        state.settleBreak(plan, over: 3_000, today: last)
        XCTAssertEqual(state.remainingBalanceCalories, 0)
        state.applyCompletedDay(last, consumed: 2600, goal: 2600, burned: 2600, isCutting: false, isPaused: true)
        state.settleBreak(plan, over: 2_000, today: after)
        state.settleBreak(plan, over: 2_000, today: after)
        XCTAssertEqual(state.remainingBalanceCalories, 600)
    }

    func testFixingABreakDayChangesWhatWasAdded() throws {
        var state = ended(300, over: 2_000)
        state = try JSONDecoder().decode(CalorieBalanceState.self, from: JSONEncoder().encode(state))
        state.settleBreak(plan, over: 1_500, today: after)
        XCTAssertEqual(state.remainingBalanceCalories, 400)
        state.settleBreak(plan, over: 0, today: after)
        XCTAssertEqual(state.remainingBalanceCalories, 300)
        // Once the next day is counted, the balance is already being paid off.
        state.applyCompletedDay(after, consumed: 2000, goal: 2100, burned: 2600, isCutting: true)
        let settled = state
        state.settleBreak(plan, over: 5_000, today: "2027-01-01")
        XCTAssertEqual(state, settled)
    }

    func testTheBalanceLimitStillHolds() {
        var state = ended(500, over: 5_000)
        XCTAssertEqual(state.remainingBalanceCalories, CalorieBalanceState.maximumBalance)
        XCTAssertEqual(state.droppedBalanceCalories, 2_000)
        state.settleBreak(plan, over: 0, today: after)
        XCTAssertEqual(state.remainingBalanceCalories, 500)
        XCTAssertEqual(state.droppedBalanceCalories, 0)
    }

    func testEndingEarlyLeavesLessRoom() throws {
        let short = try XCTUnwrap(plan.ended(on: "2026-12-26"))
        var state = balance(0)
        state.lastObservedDayIdentifier = "2026-12-25"
        state.settleBreak(short, over: 1_000, today: "2026-12-26")
        XCTAssertEqual(state.remainingBalanceCalories, 600)
    }

    func testLighterDaysEvenOutAndUnloggedDaysDoNot() {
        let eaten = [first: 4_000, "2026-12-25": 2_000, "2026-12-26": 0, "2026-12-27": 9_000]
        let goals = [first: 2_600, "2026-12-25": 2_600, "2026-12-26": 2_600]
        XCTAssertEqual(plan.over(before: after, consumed: { eaten[$0] ?? 0 }, goal: { goals[$0] }), 800)
        XCTAssertEqual(plan.over(before: "2026-12-25", consumed: { eaten[$0] ?? 0 }, goal: { goals[$0] }), 1_400)
    }

    func testTheWidgetCountsTheExtraTheDayAfter() {
        let next = CalorieModelEngine.nextDayBaseline(
            after: last, consumed: 3_600, goal: 2_600, burned: 2_600, baselineBurned: 1_900,
            settings: settings(), balance: balance(0), earlierBreakOver: 1_100
        )
        // 700 past the room, paid off at 100 a day.
        XCTAssertEqual(next?.goal, 1_400)
    }

    func testTheWidgetGoesBackTheDayAfter() {
        let next = CalorieModelEngine.nextDayBaseline(
            after: last, consumed: 1000, goal: 2600, burned: 2600, baselineBurned: 1900, settings: settings(), balance: balance(0)
        )
        XCTAssertEqual(next?.goal, 1500)
    }

    func testEndingAndExtendingABreak() throws {
        let plan = BreakPlan(until: last, from: first)
        XCTAssertNil(plan.ended(on: first))
        XCTAssertEqual(plan.ended(on: "2026-12-26"), BreakPlan(firstDay: first, lastDay: "2026-12-25"))
        XCTAssertEqual(BreakPlan(until: "2027-01-02", from: "2026-12-26", changing: plan), BreakPlan(firstDay: first, lastDay: "2027-01-02"))
        // Long over, so this is a new one.
        XCTAssertEqual(BreakPlan(until: "2027-01-12", from: "2027-01-10", changing: plan).firstDay, "2027-01-10")
        XCTAssertEqual(BreakPlan(data: try XCTUnwrap(StableJSON.string(plan))), plan)
        XCTAssertNil(BreakPlan(data: ""))
    }

    // MARK: - Recipe steps

    private func page(_ instructions: String) -> RecipePage? {
        RecipePage(html: """
        <script type="application/ld+json">{"@type":"Recipe","name":"Chili","recipeIngredient":["1 lb beef"],"recipeInstructions":\(instructions)}</script>
        """)
    }

    func testStepsInEveryFormSitesUse() {
        XCTAssertEqual(page(#"["Brown the beef.","Simmer."]"#)?.steps, ["Brown the beef.", "Simmer."])
        XCTAssertEqual(page(#""1. Brown the beef.\n2. Simmer.""#)?.steps, ["Brown the beef.", "Simmer."])
        XCTAssertEqual(page(#""<p>Brown the beef.</p><p>Simmer.</p>""#)?.steps, ["Brown the beef.", "Simmer."])
        XCTAssertEqual(page(#"""
        [{"@type":"HowToSection","name":"Start","itemListElement":[{"@type":"HowToStep","text":"Brown the beef."}]},
         {"@type":"HowToStep","name":"Simmer","text":"Simmer &frac12; hour."}]
        """#)?.steps, ["Brown the beef.", "Simmer ½ hour."])
        XCTAssertEqual(page("null")?.steps, [])
    }

    func testStepsStayWithTheSavedRecipeOnly() throws {
        let recipe = Recipe(name: "Chili", steps: ["Simmer."], link: "https://example.com/chili")
        let decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
        XCTAssertEqual(decoded.steps, ["Simmer."])
        XCTAssertEqual(decoded.page?.absoluteString, "https://example.com/chili")
        XCTAssertEqual(recipe.scaled(by: 2).steps, ["Simmer."])
        XCTAssertEqual(recipe.withLastUsedAt(Date()).link, recipe.link)
        XCTAssertEqual(recipe.duplicated(besides: [recipe]).steps, ["Simmer."])
        XCTAssertNil(recipe.entry(meal: .dinner, date: Date(), timeZoneOffset: nil).loggedRecipe?.steps)
        XCTAssertNil(Recipe(name: "Chili", link: "javascript:alert(1)").page)
    }

    func testRecipesSavedBeforeStepsStillOpen() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Chili","ingredients":[],"createdAt":0,"lastUsedAt":0}"#
        let recipe = try JSONDecoder().decode(Recipe.self, from: Data(json.utf8))
        XCTAssertNil(recipe.steps)
        XCTAssertNil(recipe.page)
    }

    // MARK: - Siri

    private func food(_ name: String, _ calories: Int = 100, amount: Double = 1, unit: String = "serving") -> CanopyFood {
        CanopyFood(name: name, calories: calories, nutrients: [:], servingAmount: amount, servingUnit: unit, origin: .logged(nil))
    }

    private func answer(_ query: String, _ names: String...) -> String {
        switch SpokenFoodMatcher(foods: names.map { food($0) }).answer(for: query) {
        case let .found(food): "found \(food.name)"
        case let .unsure(food): "unsure \(food.name)"
        case let .which(foods): "which " + foods.map(\.name).sorted().joined(separator: ", ")
        case .none: "none"
        }
    }

    func testSiriLogsAClearMatchAndAsksAboutTheRest() {
        XCTAssertEqual(answer("chicken rice bowl", "Chicken Rice Bowl", "Chicken Burrito"), "found Chicken Rice Bowl")
        XCTAssertEqual(answer("chicken", "Chicken", "Chicken Rice Bowl"), "found Chicken")
        XCTAssertEqual(answer("eggs", "Egg", "Egg Sandwich"), "found Egg")
        XCTAssertEqual(answer("cottage cheese", "2% Cottage Cheese"), "found 2% Cottage Cheese")
        XCTAssertEqual(answer("cottage cheese", "2% Cottage Cheese", "4% Cottage Cheese"), "which 2% Cottage Cheese, 4% Cottage Cheese")
        XCTAssertEqual(answer("rice", "Chicken Rice Bowl"), "unsure Chicken Rice Bowl")
        XCTAssertEqual(answer("lasagna", "Chicken Rice Bowl"), "none")
    }

    func testSiriAmounts() {
        let chicken = food("Chicken", 200, amount: 4, unit: "oz")
        XCTAssertEqual(chicken.portion(amount: 2, unit: nil)?.calories, 400)
        XCTAssertEqual(chicken.portion(amount: 2, unit: "serving")?.calories, 400)
        XCTAssertEqual(chicken.portion(amount: 8, unit: "ounces")?.calories, 400)
        XCTAssertEqual(chicken.portion(amount: 113.398, unit: "g")?.calories, 200)
        XCTAssertNil(chicken.portion(amount: 1, unit: "cup"))
        XCTAssertEqual(food("Rice", 130, amount: 100, unit: "g").portion(amount: 150, unit: nil)?.calories, 195)
        XCTAssertEqual(food("Bread", 80, amount: 1, unit: "slice").portion(amount: 2, unit: nil)?.calories, 160)

        // A new recipe that serves four starts at one serving, and one made by weight has no serving yet.
        let beef = RecipeIngredient(name: "Beef", baseCalories: 800, baseNutrients: [:], baseServingAmount: 16, servingUnit: "oz")
        XCTAssertEqual(CanopyFood(Recipe(name: "Chili", ingredients: [beef], servingAmount: 4)).portion(amount: nil, unit: nil)?.calories, 200)
        XCTAssertNil(CanopyFood(Recipe(name: "Chili", ingredients: [beef], servingAmount: 454, servingUnit: "g")).portion(amount: 2, unit: "serving"))
    }

    func testFoodsOfferWhatWasEatenLast() {
        let beef = RecipeIngredient(name: "Beef", baseCalories: 800, baseNutrients: [:], baseServingAmount: 16, servingUnit: "oz")
        let old = Recipe(name: "Chili", ingredients: [beef], servingAmount: 4)
        let new = Recipe(name: "Chili", ingredients: [beef], servingAmount: 4)
        let unused = Recipe(name: "Stew", ingredients: [beef], servingAmount: 4)
        let entry = CanopyPortion(CanopyFood(old), amount: 2).entry(meal: .dinner, date: Date(), timeZoneOffset: nil)

        let (foods, byName) = CanopyFoodLibrary.gather(recipes: [new, old, unused], saved: [], history: [entry])
        // Two recipes share the name, so it is the one that was logged.
        XCTAssertEqual(byName["chili"]?.id, "recipe-\(old.id)")
        XCTAssertEqual(byName["chili"]?.usualAmount, 2)
        XCTAssertEqual(foods.first { $0.name == "Chili" }?.isNewRecipe, false)
        XCTAssertEqual(foods.first { $0.name == "Stew" }?.isNewRecipe, true)
    }

    func testRecipesForThisMealComeFirst() {
        let beef = RecipeIngredient(name: "Beef", baseCalories: 800, baseNutrients: [:], baseServingAmount: 16, servingUnit: "oz")
        func recipe(_ name: String) -> Recipe { Recipe(name: name, ingredients: [beef], servingAmount: 4) }
        let chili = recipe("Chili"), otherChili = recipe("Chili"), oats = recipe("Oats"), wrap = recipe("Wrap"), new = recipe("New")
        var history: [MealEntry] = []
        func log(_ recipe: Recipe, _ meal: MealGroup, _ times: Int = 1) {
            for _ in 0..<times {
                history.append(CanopyPortion(CanopyFood(recipe)).entry(meal: meal, date: Date(timeIntervalSince1970: 1e9 - Double(history.count)), timeZoneOffset: nil))
            }
        }
        log(chili, .dinner, 3)
        log(oats, .breakfast, 9)
        log(oats, .dinner)
        log(wrap, .lunch, 2)
        log(wrap, .dinner)
        // Older than the latest 20, so an old habit no longer counts.
        log(chili, .lunch, 17)
        log(chili, .breakfast, 40)
        // Logged without its recipe, so only the name says which it was.
        history.append(MealEntry(id: UUID(), name: "wrap", calories: 200, nutrientValues: [:], createdAt: Date(timeIntervalSince1970: 1), mealGroup: .dinner))

        let recipes = [chili, otherChili, oats, wrap, new]
        let meals = CanopyFoodLibrary.usualMeals(of: recipes, history: history)
        XCTAssertEqual(meals[chili.id], [.lunch])
        XCTAssertEqual(meals[oats.id], [.breakfast])
        XCTAssertEqual(meals[wrap.id], [.lunch, .dinner])
        XCTAssertNil(meals[otherChili.id])
        XCTAssertNil(meals[new.id])

        var library = CanopyFoodLibrary()
        library.foods = recipes.map { CanopyFood($0) } + [food("Rice")]
        library.recipeMeals = meals
        XCTAssertEqual(library.recipes(for: .lunch).usual.map(\.name), ["Chili", "Wrap"])
        XCTAssertEqual(library.recipes(for: .lunch).others.count, 3)
        XCTAssertTrue(library.recipes(for: .snack).usual.isEmpty)
        // Only five come first. The rest keep their place among the others, latest first.
        let dinners = (1...7).map { recipe("Dinner \($0)") }
        library.foods = (dinners.prefix(6) + [new] + dinners.suffix(1)).map { CanopyFood($0) }
        library.recipeMeals = Dictionary(uniqueKeysWithValues: dinners.map { ($0.id, [.dinner]) })
        XCTAssertEqual(library.recipes(for: .dinner).usual.map(\.name), (1...5).map { "Dinner \($0)" })
        XCTAssertEqual(library.recipes(for: .dinner).others.map(\.name), ["Dinner 6", "New", "Dinner 7"])
        XCTAssertEqual(MealGroup.allCases.map(\.pluralTitle), ["breakfasts", "lunches", "dinners", "snacks"])
    }

    func testSiriHearsTheAmountInTheSentence() {
        let matcher = SpokenFoodMatcher(foods: [food("Eggs"), food("7 Up"), food("2% Milk")])
        func taken(_ query: String) -> FoodResolutionRequest {
            SpokenFoodLogger.amountTaken(from: FoodResolutionRequest(query: query), for: matcher)
        }
        XCTAssertEqual(taken("I had 2 eggs").amount, 2)
        XCTAssertEqual(taken("I had 2 eggs").query, "eggs")
        XCTAssertNil(taken("7 up").amount)
        XCTAssertNil(taken("2 percent milk").amount)
        XCTAssertEqual(taken("150 grams of rice").amount, 150)
    }

    func testSiriSaysWhatIsLeft() {
        func today(eaten: Int, protein: Int) -> WidgetCalorieSnapshot {
            WidgetCalorieSnapshot(
                updatedAt: Date(), consumedCalories: eaten, goalCalories: 2000, burnedCalories: 2400, caloriesLeft: max(2000 - eaten, 0),
                progress: 0, goalTypeRaw: "deficit", selectedAppIconChoiceRaw: "standard",
                trackedNutrients: [.init(key: "g_protein", name: "Protein", unit: "g", total: protein, goal: 150, progress: 0)]
            )
        }
        XCTAssertEqual(SpokenFoodLogger.left(in: today(eaten: 1154, protein: 88)), "You have 846 calories and 62 grams of protein left today.")
        XCTAssertEqual(SpokenFoodLogger.left(in: today(eaten: 1500, protein: 160)), "You have 500 calories left today, and you've reached your protein goal.")
        XCTAssertEqual(SpokenFoodLogger.caloriesLeft(in: today(eaten: 2040, protein: 0)), "You're 40 over your goal.")
    }
}
