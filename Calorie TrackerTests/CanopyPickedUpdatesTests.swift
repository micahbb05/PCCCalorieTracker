import XCTest
@testable import Calorie_Tracker

/// Fixing a food in recipes, goals that keep their past, undoing a change, and food logged on the Watch.
@MainActor
final class CanopyPickedUpdatesTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "CanopyPickedUpdatesTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    // MARK: Fix a food everywhere

    private func saved(_ calories: Int, _ amount: Double = 1, _ unit: String = "cup", name: String = "Yogurt", id: UUID, protein: Int = 25) -> QuickAddFood {
        QuickAddFood(id: id, name: name, calories: calories, nutrientValues: ["g_protein": protein], servingAmount: amount, servingUnit: unit, createdAt: .distantPast)
    }

    private func ingredient(_ calories: Int, _ amount: Double = 1, _ unit: String = "cup", name: String = "Yogurt", source: UUID?, times: Double = 1, protein: Int = 25) -> RecipeIngredient {
        RecipeIngredient(sourceQuickAddID: source, name: name, baseCalories: calories, baseNutrients: ["g_protein": protein], baseServingAmount: amount, servingUnit: unit, logMultiplier: times)
    }

    private func recipe(_ name: String, _ ingredients: RecipeIngredient...) -> Recipe { Recipe(name: name, ingredients: ingredients) }

    func testFixReachesOnlyRecipesWithTheFood() throws {
        let id = UUID()
        let oats = recipe("Oats", ingredient(150, source: id), ingredient(270, name: "Oats", source: UUID()))
        let old = recipe("Before links", ingredient(150, source: nil, times: 0.5))
        let other = recipe("Other", ingredient(150, name: "Milk", source: UUID()))
        let ownNumbers = recipe("Own", ingredient(90, name: "Skyr", source: id))
        let fix = try XCTUnwrap(CanopyRecipeFix(from: saved(150, id: id), to: saved(120, id: id), in: [oats, old, other, ownNumbers]))
        XCTAssertEqual(fix.changes.map(\.new.totalCalories), [390, 60])
        XCTAssertEqual(fix.changes[0].new.ingredients.map(\.id), oats.ingredients.map(\.id))
        XCTAssertEqual(fix.changes[0].new.ingredients[1], oats.ingredients[1])
        XCTAssertEqual(fix.changes[1].new.ingredients[0].loggedServingAmount, 0.5, accuracy: 0.0001)
        XCTAssertEqual(fix.changes[1].new.ingredients[0].sourceQuickAddID, id)
    }

    func testNothingToAskWhenNothingChanges() {
        let id = UUID()
        let oats = recipe("Oats", ingredient(150, source: id))
        XCTAssertNil(CanopyRecipeFix(from: saved(150, id: id), to: saved(150, name: "Greek Yogurt", id: id), in: [oats]))
        XCTAssertNil(CanopyRecipeFix(from: saved(150, id: id), to: saved(120, id: id), in: []))
        XCTAssertNotNil(CanopyRecipeFix(from: saved(150, id: id), to: saved(150, id: id, protein: 20), in: [oats]))
    }

    func testFixKeepsTheAmountEatenAcrossUnits() throws {
        let id = UUID()
        // 200 g in the recipe. The food becomes 100 cal for 4 oz (113.4 g).
        let grams = try XCTUnwrap(ingredient(150, 100, "g", source: id, times: 2).fixed(from: saved(150, 100, "g", id: id), to: saved(100, 4, "oz", id: id)))
        XCTAssertEqual(grams.servingUnit, "g")
        XCTAssertEqual(grams.loggedServingAmount, 200, accuracy: 0.001)
        XCTAssertEqual(grams.loggedCalories, 176)
        // Two pieces stay two servings when a piece turns out to be 40 g.
        let pieces = try XCTUnwrap(ingredient(80, 1, "piece", source: id, times: 2).fixed(from: saved(80, 1, "piece", id: id), to: saved(90, 40, "g", id: id)))
        XCTAssertEqual(pieces.loggedServingAmount, 80, accuracy: 0.001)
        XCTAssertEqual(pieces.loggedCalories, 180)
    }

    func testRecipeWeightFollowsTheFix() throws {
        let id = UUID()
        var pieces = recipe("Two", ingredient(80, 1, "piece", source: id, times: 2))
        pieces.useAutomaticServing()
        let fix = try XCTUnwrap(CanopyRecipeFix(from: saved(80, 1, "piece", id: id), to: saved(90, 40, "g", id: id), in: [pieces]))
        XCTAssertEqual(fix.changes[0].new.servingAmount, 80)
        XCTAssertEqual(fix.changes[0].new.servingUnit, "g")
    }

    // MARK: Goals keep their past

    func testEarlierDaysKeepTheirGoal() {
        var history = NutrientGoalHistory()
        history.record(from: ["g_protein": 150], to: ["g_protein": 165], yesterday: "2026-12-09")
        // Dragging past 165 the same day doesn't count as a goal.
        history.record(from: ["g_protein": 165], to: ["g_protein": 180], yesterday: "2026-12-09")
        history.record(from: ["g_protein": 180], to: ["g_protein": 170], yesterday: "2026-12-20")
        XCTAssertEqual(history.goal(for: "g_protein", on: "2026-11-01"), 150)
        XCTAssertEqual(history.goal(for: "g_protein", on: "2026-12-09"), 150)
        XCTAssertEqual(history.goal(for: "g_protein", on: "2026-12-10"), 180)
        XCTAssertEqual(history.goal(for: "g_protein", on: "2026-12-20"), 180)
        XCTAssertNil(history.goal(for: "g_protein", on: "2026-12-21"))
        XCTAssertNil(history.goal(for: "g_fiber", on: "2026-12-01"))
        XCTAssertEqual(NutrientGoalHistory(data: history.data), history)
    }

    func testNewlyTrackedNutrientHasNoPast() {
        var history = NutrientGoalHistory()
        history.record(from: ["g_protein": 150], to: ["g_protein": 150, "g_fiber": 28], yesterday: "2026-12-09")
        history.record(from: ["g_protein": 150, "g_fiber": 28], to: ["g_protein": 150, "g_fiber": 35], yesterday: "2026-12-09")
        XCTAssertNil(history.goal(for: "g_fiber", on: "2026-12-01"))
        XCTAssertNil(history.goal(for: "g_protein", on: "2026-12-01"))
    }

    func testHistoriesFromTwoDevicesAreCombined() {
        let mine = #"{"g_protein":{"2026-12-09":150}}"#, theirs = #"{"g_protein":{"2026-12-01":120,"2026-12-09":1},"g_fat":{"2026-12-05":60}}"#
        let all = NutrientGoalHistory(data: NutrientGoalHistory.combinedData(mine, theirs))
        XCTAssertEqual(all.past, ["g_protein": ["2026-12-01": 120, "2026-12-09": 150], "g_fat": ["2026-12-05": 60]])
        XCTAssertNil(NutrientGoalHistory.combinedData(nil, nil))
        XCTAssertEqual(NutrientGoalHistory(data: "{broken"), NutrientGoalHistory())
    }

    func testRestoringAddsGoalsUsedBefore() {
        var backup = LogBackup()
        backup.texts[NutrientGoalHistory.key] = #"{"g_protein":{"2026-12-01":120}}"#
        XCTAssertEqual(
            backup.restored(onto: LogBackup()).result.texts[NutrientGoalHistory.key], #"{"g_protein":{"2026-12-01":120}}"#
        )
    }

    func testTrendJudgesEachDayByItsOwnGoal() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let days = (0..<3).map { index in
            ContentView.CalorieGraphPoint(
                dayIdentifier: "day\(index)", date: Date(timeIntervalSince1970: Double(index) * 86_400), calories: 2000, goal: 2200, burned: 2500
            )
        }
        let trend = CanopyNutrientTrend.trends(
            for: [NutrientCatalog.definition(for: "g_protein")], days: days, range: .sevenDays, calendar: calendar,
            goal: { _, day in day == "day2" ? 180 : 150 }, totals: { _ in ["g_protein": 155] }
        )[0]
        XCTAssertEqual(trend.bars.map(\.goal), [150, 150, 180])
        XCTAssertEqual(trend.goal, 180)
        XCTAssertEqual(trend.summary, "Reached on 2 of 3 days")
    }

    // MARK: Undo a change

    private func entry(_ calories: Int, _ amount: Double, name: String = "Rice", meal: MealGroup = .lunch, id: UUID = UUID()) -> MealEntry {
        MealEntry(id: id, name: name, calories: calories, nutrientValues: ["g_protein": 3], servingAmount: amount, servingUnit: "g", createdAt: Date(timeIntervalSince1970: 0), mealGroup: meal, timeZoneOffset: 0)
    }

    func testChangeIsDescribed() {
        let old = entry(130, 100)
        XCTAssertNil(entry(130, 100).canopyChange(from: old))
        XCTAssertEqual(entry(20, 15).canopyChange(from: old), "Changed to 15 g")
        XCTAssertEqual(entry(90, 15).canopyChange(from: old), "Changed Rice")
        XCTAssertNil(entry(130, 100, meal: .dinner).canopyChange(from: old))
        XCTAssertNil(entry(130, 100, name: "Brown rice").canopyChange(from: old))
        XCTAssertEqual(entry(90, 100, meal: .dinner).canopyChange(from: old), "Changed Rice")
    }

    // MARK: Watch

    private func offerRice() throws -> (store: WatchFoodStore, food: WatchFood, savedID: UUID) {
        let store = WatchFoodStore(defaults: defaults), savedID = UUID()
        store.offer([.lunch: [(entry(130, 100), savedID)]], schedule: Array(repeating: .lunch, count: 48))
        let menu = try JSONDecoder().decode(WatchFoodMenu.self, from: Data(XCTUnwrap(store.menuText).utf8))
        XCTAssertEqual(menu.meal(at: Date()), "lunch")
        return (store, try XCTUnwrap(menu.foods["lunch"]?.first), savedID)
    }

    func testWatchFoodIsLoggedOnceWithItsNutrients() throws {
        let (store, food, savedID) = try offerRice()
        let sent = WatchLogRequest(food: food, meal: "lunch")
        let request = try XCTUnwrap(WatchLogRequest(payload: sent.payload))
        XCTAssertTrue(store.receive(request))
        XCTAssertFalse(store.receive(request))
        XCTAssertEqual(store.inbox.received(includingWaiting: false), [])
        let today = CalorieModelEngine.dayIdentifier()
        XCTAssertEqual(store.withWaiting([], on: today).map(\.id), [sent.id])
        XCTAssertEqual(store.withWaiting([], on: "2020-01-01"), [])

        let taken = store.take()
        XCTAssertEqual(taken.added.map(\.entry.id), [sent.id])
        XCTAssertEqual(taken.added[0].entry.nutrientValues, ["g_protein": 3])
        XCTAssertEqual(taken.added[0].entry.servingAmount, 100)
        XCTAssertEqual(taken.added[0].entry.mealGroup, .lunch)
        XCTAssertEqual(taken.added[0].savedFoodID, savedID)
        // The slower copy arrives after it was logged, and maybe deleted.
        XCTAssertFalse(store.receive(request))
        XCTAssertTrue(store.take().added.isEmpty)
        XCTAssertEqual(store.inbox.received(includingWaiting: false), [sent.id.uuidString])
    }

    func testWatchUndoInAnyOrder() throws {
        let (store, food, _) = try offerRice()
        let early = WatchLogRequest(food: food, meal: "lunch")
        store.receive(early.removal)
        store.receive(early)
        XCTAssertTrue(store.take().added.isEmpty)

        let waiting = WatchLogRequest(food: food, meal: "lunch")
        store.receive(waiting)
        store.receive(waiting.removal)
        let none = store.take()
        XCTAssertTrue(none.added.isEmpty && none.removed.isEmpty)

        let logged = WatchLogRequest(food: food, meal: "lunch")
        store.receive(logged)
        let entry = store.take().added[0].entry
        store.receive(logged.removal)
        XCTAssertEqual(store.withWaiting([entry], on: CalorieModelEngine.dayIdentifier()), [])
        XCTAssertEqual(store.take().removed, [logged.id])
    }

    func testFoodNoLongerOfferedIsStillLogged() {
        let store = WatchFoodStore(defaults: defaults)
        store.receive(WatchLogRequest(food: WatchFood(id: "gone", name: "Soup", calories: 210), meal: "dinner"))
        let added = store.take().added
        XCTAssertEqual(added.map(\.entry.name), ["Soup"])
        XCTAssertEqual(added.map(\.entry.calories), [210])
    }

    func testWatchCountsFoodUntilTheIPhoneDoes() {
        let request = WatchLogRequest(food: WatchFood(id: "a", name: "Soup", calories: 210), meal: "dinner")
        var outbox = WatchLogOutbox()
        outbox.add(request)
        XCTAssertEqual(outbox.takeUnsent(), [request])
        XCTAssertEqual(outbox.takeUnsent(), [])
        XCTAssertEqual(outbox.unconfirmed, [request])
        outbox.confirm([request.id])
        XCTAssertEqual(outbox.unconfirmed, [])
        outbox.remove(request)
        XCTAssertEqual(outbox.removed, [request.id])
        XCTAssertEqual(outbox.takeUnsent(), [request.removal])

        // Undone before it could be sent, so there is nothing to send.
        let quick = WatchLogRequest(food: WatchFood(id: "a", name: "Soup", calories: 210), meal: "dinner")
        outbox.add(quick)
        outbox.remove(quick)
        XCTAssertEqual(outbox.takeUnsent(), [])
        XCTAssertEqual(outbox.unconfirmed, [])
    }
}
