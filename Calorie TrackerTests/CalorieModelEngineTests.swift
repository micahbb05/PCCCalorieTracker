import XCTest
@testable import Calorie_Tracker

@MainActor
final class CalorieModelEngineTests: XCTestCase {
    private let tuesday = "2026-12-22"
    private let friday = "2026-12-25"
    private let profile = BMRProfile(age: 30, sex: .male, heightFeet: 5, heightInches: 10, weightPounds: 180)

    private func balance(_ remaining: Int, observed: String? = nil) -> CalorieBalanceState {
        var state = CalorieBalanceState.default
        state.isEnabled = true
        state.remainingBalanceCalories = remaining
        state.lastObservedDayIdentifier = observed
        return state
    }

    private func meal(_ calories: Int, on day: String) -> MealEntry {
        MealEntry(
            id: UUID(), name: "Meal", calories: calories, nutrientValues: [:],
            createdAt: CalorieModelEngine.date(fromDayIdentifier: day)!.addingTimeInterval(43_200),
            mealGroup: .lunch
        )
    }

    private func state() -> BackgroundWidgetRefreshService.StoredState {
        var state = BackgroundWidgetRefreshService.StoredState()
        state.planningMode = .calorieBased
        state.lastDayIdentifier = tuesday
        state.calibrationState.isEnabled = false
        return state
    }

    private func snapshot(
        _ state: BackgroundWidgetRefreshService.StoredState,
        today: String? = nil,
        activity: BackgroundWidgetRefreshService.Activity? = nil
    ) -> WidgetCalorieSnapshot {
        BackgroundWidgetRefreshService.makeSnapshot(
            state: state, today: today ?? tuesday, profile: profile, activity: activity
        )
    }

    private var bmr: Int { CalorieModelEngine.bmr(for: profile)! }

    func testWidgetGoalIncludesCalorieBalance() {
        var state = state()
        state.calorieBalanceState = balance(700, observed: "2026-12-21")
        XCTAssertEqual(snapshot(state).goalCalories, bmr - 500 - 100)
    }

    func testWidgetHonorsFixedGoalAndManualBMR() {
        var state = state()
        state.goalType = .fixed
        state.fixedGoalCalories = 2100
        XCTAssertEqual(snapshot(state).goalCalories, 2100)

        state.goalType = .deficit
        state.bmrSource = .manual
        state.manualBMRCalories = 1900
        XCTAssertEqual(snapshot(state).goalCalories, 1400)
    }

    func testUnreadableHealthKeepsSavedBurn() {
        var state = state()
        state.burnedArchive[tuesday] = 2600
        state.dailyEntryArchive[tuesday] = [meal(800, on: tuesday)]
        let result = snapshot(state)
        XCTAssertEqual(result.burnedCalories, 2600)
        XCTAssertEqual(result.caloriesLeft, 2600 - 500 - 800)
    }

    func testSecondaryWidgetUsesPublishedTotalsWithNewlyLoggedFood() {
        var state = state()
        state.usesPrimaryDeviceTotals = true
        state.planningMode = .weightGoal
        state.goalArchive[tuesday] = 2300
        state.burnedArchive[tuesday] = 2600
        state.goalTypeByDay[tuesday] = ContentView.GoalType.deficit.rawValue
        state.dailyEntryArchive[tuesday] = [meal(800, on: tuesday)]

        let result = snapshot(state)
        XCTAssertEqual(result.goalCalories, 2300)
        XCTAssertEqual(result.burnedCalories, 2600)
        XCTAssertEqual(result.caloriesLeft, 1500)
        XCTAssertEqual(result.goalTypeRaw, ContentView.GoalType.deficit.rawValue)
        XCTAssertNil(result.nextDayGoalCalories)
        XCTAssertTrue(result.isGoalKnown)
        XCTAssertTrue(result.followsPrimaryDevice)
    }

    func testSecondaryWidgetHasNoGoalUntilThePrimarySendsIt() throws {
        var state = state()
        state.usesPrimaryDeviceTotals = true
        state.goalArchive["2026-12-21"] = 2300
        state.burnedArchive["2026-12-21"] = 2600
        state.dailyEntryArchive[tuesday] = [meal(320, on: tuesday)]

        let waiting = snapshot(state)
        XCTAssertFalse(waiting.isGoalKnown)
        XCTAssertEqual(waiting.consumedCalories, 320)
        XCTAssertEqual(try JSONDecoder().decode(WidgetCalorieSnapshot.self, from: JSONEncoder().encode(waiting)).isGoalKnown, false)

        // The same goal as the stand-in still has to be saved once it is real.
        state.goalArchive[tuesday] = waiting.goalCalories
        state.burnedArchive[tuesday] = waiting.burnedCalories
        let known = snapshot(state)
        XCTAssertTrue(known.isGoalKnown)
        XCTAssertFalse(WidgetSnapshotStore.isEquivalentContent(waiting, known))

        state.usesPrimaryDeviceTotals = false
        state.goalArchive = [:]
        XCTAssertTrue(snapshot(state).isGoalKnown)
    }

    func testActivityRaisesBurnAndGoalTogether() {
        let result = snapshot(state(), activity: .init(steps: 10_000, distanceMeters: 7_500, workouts: []))
        XCTAssertGreaterThan(result.burnedCalories, bmr)
        XCTAssertEqual(result.goalCalories, result.burnedCalories - 500)
    }

    /// Midnight in the widget, a background refresh, and opening the app must all agree.
    func testNewDayMatchesWhetherOrNotTheAppWasOpened() throws {
        var state = state()
        state.calorieBalanceState = balance(700, observed: "2026-12-21")
        state.burnedArchive[tuesday] = 2300
        state.goalArchive[tuesday] = 1700
        state.dailyEntryArchive[tuesday] = [meal(2500, on: tuesday)]
        let tonight = snapshot(state)
        let tomorrow = "2026-12-23"
        let background = snapshot(state, today: tomorrow)

        var opened = state
        opened.calorieBalanceState.applyCompletedDay(
            tuesday, consumed: 2500, goal: 1700, burned: 2300, isCutting: true
        )
        opened.lastDayIdentifier = tomorrow
        let app = snapshot(opened, today: tomorrow)

        XCTAssertEqual(opened.calorieBalanceState.remainingBalanceCalories, 800)
        XCTAssertEqual(tonight.nextDayGoalCalories, app.goalCalories)
        XCTAssertEqual(background.goalCalories, app.goalCalories)
        XCTAssertEqual(app.consumedCalories, 0)
    }

    /// The night a break ends, what it went past its room by reaches the goal everywhere at once.
    func testBreakExtraMatchesWhetherOrNotTheAppWasOpened() {
        var state = state()
        let monday = "2026-12-21", tomorrow = "2026-12-23"
        state.breakPlan = BreakPlan(firstDay: monday, lastDay: tuesday)
        state.calorieBalanceState = balance(0, observed: monday)
        for (day, calories) in [(monday, 2_700), (tuesday, 2_500)] {
            state.burnedArchive[day] = 2_000
            state.goalArchive[day] = 2_000
            state.dailyEntryArchive[day] = [meal(calories, on: day)]
        }
        // 1,200 over with room for 400, paid off at 100 a day.
        XCTAssertEqual(snapshot(state).goalCalories, 2_000)
        XCTAssertEqual(snapshot(state).nextDayGoalCalories, bmr - 500 - 100)
        XCTAssertEqual(snapshot(state, today: tomorrow).goalCalories, bmr - 500 - 100)
    }

    func testNextDayUsesWeekendAmount() {
        var state = state()
        state.weekendCalories = 200
        XCTAssertEqual(snapshot(state, today: friday).goalCalories, bmr - 500)
        XCTAssertEqual(snapshot(state, today: friday).nextDayGoalCalories, bmr - 200)
    }

    func testCompletedDayCountsOnceEvenIfTheDateMovesBack() {
        var state = balance(0, observed: "2026-12-20")
        XCTAssertTrue(state.applyCompletedDay(tuesday, consumed: 2300, goal: 1500, burned: 2000, isCutting: true))
        let settled = state
        for day in [tuesday, "2026-12-21"] {
            XCTAssertFalse(state.applyCompletedDay(day, consumed: 2300, goal: 1500, burned: 2000, isCutting: true))
        }
        XCTAssertEqual(state, settled)
        XCTAssertEqual(state.remainingBalanceCalories, 300)
    }

    func testSyncKeepsTheBalanceThatCountedTheLatestDay() {
        let older = balance(100, observed: "2026-12-20")
        let newer = balance(400, observed: "2026-12-21")
        XCTAssertEqual(CalorieBalanceState.moreCurrent(primary: older, secondary: newer), newer)
        XCTAssertEqual(CalorieBalanceState.moreCurrent(primary: newer, secondary: older), newer)
        // A reset has no counted day and must not be undone by an older copy.
        XCTAssertEqual(CalorieBalanceState.moreCurrent(primary: .default, secondary: newer), .default)
    }

    func testFreshWorkoutsAreNotAddedToSyncedCopies() {
        func run(_ calories: Int) -> ExerciseEntry {
            ExerciseEntry(id: UUID(), exerciseType: .cycling, durationMinutes: 30, calories: calories, createdAt: Date())
        }
        let local = [run(300)], synced = [run(298)]
        XCTAssertEqual(ContentView.effectiveWorkouts(local: local, synced: synced, usesSyncedSource: false, hasFreshLocalData: true), local)
        XCTAssertEqual(ContentView.effectiveWorkouts(local: [], synced: synced, usesSyncedSource: false, hasFreshLocalData: false), synced)
        XCTAssertEqual(ContentView.effectiveWorkouts(local: [], synced: synced, usesSyncedSource: false, hasFreshLocalData: true), [])
        XCTAssertEqual(ContentView.effectiveWorkouts(local: local, synced: synced, usesSyncedSource: true, hasFreshLocalData: true), synced)
    }

    func testWatchEntriesKeepFullTotal() {
        let meals = (0..<20).map { _ in meal(100, on: tuesday) }
        let payload = WatchAppSyncService.entriesPayload(for: meals)
        XCTAssertEqual(payload.count, 12)
        XCTAssertEqual(payload.reduce(0) { $0 + ($1["calories"] as! Int) }, 2000)
    }

    func testSameNumbersOnANewDayAreNotTreatedAsUnchanged() {
        func snapshot(_ date: Date) -> WidgetCalorieSnapshot {
            BackgroundWidgetRefreshService.makeSnapshot(state: state(), today: tuesday, profile: profile, activity: nil, now: date)
        }
        let now = Date()
        XCTAssertTrue(WidgetSnapshotStore.isEquivalentContent(snapshot(now), snapshot(now)))
        XCTAssertFalse(WidgetSnapshotStore.isEquivalentContent(snapshot(now), snapshot(now.addingTimeInterval(-86_400))))
    }

    private func correction() -> CompletedDayCorrection {
        // Eaten 2,600 against a burn of 2,300 last seen at 6 PM.
        let before = balance(0, observed: "2026-12-21")
        var after = before
        after.applyCompletedDay(tuesday, consumed: 2600, goal: 1800, burned: 2300, isCutting: true)
        return CompletedDayCorrection(dayIdentifier: tuesday, balanceBefore: before, balanceAfter: after)
    }

    func testLateActivityLowersTheBalance() {
        let correction = correction()
        XCTAssertEqual(correction.balanceAfter.remainingBalanceCalories, 300)
        let totals = CompletedDayCorrection.totals(savedGoal: 1800, savedBurned: 2300, fullDayBurned: 2550, goalType: .deficit)
        XCTAssertEqual(totals.burned, 2550)
        XCTAssertEqual(totals.goal, 2050)
        let corrected = correction.correctedBalance(
            current: correction.balanceAfter, consumed: 2600, goal: totals.goal, burned: totals.burned, isCutting: true
        )
        XCTAssertEqual(corrected.remainingBalanceCalories, 50)
        XCTAssertEqual(corrected.lastObservedDayIdentifier, tuesday)
    }

    func testCorrectionNeverLowersBurnOrMovesAFixedGoal() {
        let lower = CompletedDayCorrection.totals(savedGoal: 1800, savedBurned: 2300, fullDayBurned: 1900, goalType: .deficit)
        XCTAssertEqual(lower.goal, 1800)
        XCTAssertEqual(lower.burned, 2300)
        let fixed = CompletedDayCorrection.totals(savedGoal: 2000, savedBurned: 2300, fullDayBurned: 2500, goalType: .fixed)
        XCTAssertEqual(fixed.goal, 2000)
        XCTAssertEqual(fixed.burned, 2500)
    }

    func testCorrectionLeavesAUserResetAlone() {
        let correction = correction()
        let reset = balance(0)
        XCTAssertEqual(
            correction.correctedBalance(current: reset, consumed: 2600, goal: 2050, burned: 2550, isCutting: true), reset
        )
    }

    func testPendingCorrectionSurvivesRelaunch() {
        let name = "CompletedDayCorrection-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        correction().save(defaults: defaults)
        XCTAssertEqual(CompletedDayCorrection.load(defaults: defaults), correction())
        CompletedDayCorrection.clear(defaults: defaults)
        XCTAssertNil(CompletedDayCorrection.load(defaults: defaults))
    }
}
