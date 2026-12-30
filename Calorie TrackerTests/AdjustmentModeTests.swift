import XCTest
@testable import Calorie_Tracker

@MainActor
final class AdjustmentModeTests: XCTestCase {
    private let monday = "2026-12-21"
    private let tuesday = "2026-12-22"
    private let weekly = BurnAdjustment(base: 400)
    private let learned = BurnAdjustment(base: 500, activityShare: 0.7)

    func testWeeklyAdjustmentMatchesThePlainOffset() {
        XCTAssertEqual(weekly.burned(formula: 2100, resting: 1700), 2500)
        XCTAssertEqual(weekly.formula(burned: 2500, resting: 1700), 2100)
    }

    func testLearnedAdjustmentCountsPartOfActivityAndReverses() {
        XCTAssertEqual(learned.burned(formula: 2100, resting: 1700), 1700 + 280 + 500)
        XCTAssertEqual(learned.formula(burned: 2480, resting: 1700), 2100)
    }

    private func ledger() -> AdjustmentLedger {
        var ledger = AdjustmentLedger()
        for day in [monday, tuesday] {
            ledger.reconcile(
                day, burned: 2500, goal: 2000, goalFollowsBurned: true, resting: 1700,
                adjustments: [.weekly: weekly, .learned: learned]
            )
        }
        return ledger
    }

    func testFinalHealthCountReachesBothMethods() {
        var ledger = ledger()
        ledger.reconcile(monday, burned: 2600, goal: 2100, goalFollowsBurned: true, resting: 1700, adjustments: [:])
        XCTAssertEqual(ledger.days[monday]?.weekly?.burned, 2600)
        XCTAssertEqual(ledger.days[monday]?.learned?.burned, 1700 + 350 + 500)
        XCTAssertEqual(ledger.days[monday]?.learned?.goal, 2050)
    }

    func testLearnedBurnFindsTheRealBurn() throws {
        // Really burns 2,400 a day while the formulas say 2,000, and eats 2,000.
        let days = (0..<120).map { index in
            LearnedBurnEngine.Day(
                measured: (1700, 300), intake: 2000, digestion: 200,
                pounds: 180 - Double(index) * 400 / LearnedBurnEngine.caloriesPerPound
            )
        }
        let estimate = try XCTUnwrap(LearnedBurnEngine.estimate(for: tuesday, from: days))
        XCTAssertEqual(Double(estimate.averageBurn), 2400, accuracy: 15)
        XCTAssertNil(LearnedBurnEngine.estimate(for: tuesday, from: []))
    }

    func testFoodPredictsWeightWithTheLearnedBurn() throws {
        // Loses 400 calories' worth a day, though the formulas say food and burn are even.
        let pounds = { (index: Int) in 180 - Double(index) * 400 / LearnedBurnEngine.caloriesPerPound }
        var days = (0..<120).map { LearnedBurnEngine.Day(measured: (1700, 300), intake: 2000, digestion: 200, pounds: pounds($0)) }
        days[60].intake = nil
        days.append(.init(pounds: pounds(120)))
        let history = try XCTUnwrap(LearnedBurnEngine.weightHistory(from: days))
        XCTAssertEqual(history.weights.count, days.count)
        XCTAssertEqual(try XCTUnwrap(history.weights[120]), pounds(120), accuracy: 0.2)
        XCTAssertEqual(history.changes[90..<120].compactMap { $0 }.reduce(0, +), pounds(120) - pounds(90), accuracy: 0.3)
        XCTAssertNil(history.changes[60])
        XCTAssertNil(history.changes[120])
    }

    func testWrongFoodDaysAreLeftOut() throws {
        var days = (0..<120).map { index in
            LearnedBurnEngine.Day(
                measured: (1700, 300), intake: 2000, digestion: 200,
                pounds: 180 - Double(index) * 400 / LearnedBurnEngine.caloriesPerPound
            )
        }
        days[100].intake = nil
        let estimate = try XCTUnwrap(LearnedBurnEngine.estimate(for: tuesday, from: days))
        XCTAssertEqual(Double(estimate.averageBurn), 2400, accuracy: 25)
    }

    // MARK: - Starting

    func testStartingEstimateCountsMoreThanRestAndActivity() {
        let starting = LearnedBurnEngine.startingAdjustment(resting: 1700)
        XCTAssertEqual(starting.burned(formula: 1700, resting: 1700), 2380)
        XCTAssertEqual(starting.burned(formula: 2100, resting: 1700), 2580)
        XCTAssertEqual(starting.formula(burned: 2580, resting: 1700), 2100)
    }

    func testLearningStartsCloseToTheStartingEstimate() throws {
        let day = LearnedBurnEngine.Day(measured: (1700, 300), intake: 2530, digestion: 250, pounds: 180)
        let estimate = try XCTUnwrap(LearnedBurnEngine.estimate(for: tuesday, from: [day]))
        let starting = LearnedBurnEngine.startingAdjustment(resting: 1700).burned(formula: 2000, resting: 1700)
        XCTAssertEqual(Double(estimate.averageBurn), Double(starting), accuracy: 5)
        XCTAssertNil(LearnedBurnEngine.estimate(for: tuesday, from: [.init(measured: (1700, 300), intake: 2530)]), "No weigh-ins")
    }

    func testOffAndNewPeopleGetTheStartingEstimate() {
        var ledger = AdjustmentLedger()
        XCTAssertTrue(ledger.moveToLearned(on: tuesday, isLearning: true, weeklyOffset: 0, weeks: 0))
        let starting = LearnedBurnEngine.startingAdjustment(resting: 1700)
        XCTAssertEqual(ledger.adjustments(resting: 1700, isLearning: true, weeklyOffset: 0)[.learned], starting)
        ledger.estimate = estimate(base: 500)
        XCTAssertEqual(ledger.adjustments(resting: 1700, isLearning: true, weeklyOffset: 0)[.learned]?.base, 500)
        XCTAssertEqual(ledger.adjustments(resting: 1700, isLearning: false, weeklyOffset: 0)[.learned], starting)
    }

    // MARK: - Moving from Weekly

    private func estimate(base: Int, margin: Int = 100) -> LearnedBurnEngine.Estimate {
        .init(day: tuesday, base: base, averageBurn: 1910 + base, margin: margin, averageMeasured: 1910, foodDays: 60, weighIns: 40)
    }

    /// Someone who used Weekly, with 1,700 at rest and 300 of activity a day.
    private func weeklyLedger(estimate: LearnedBurnEngine.Estimate?) -> AdjustmentLedger {
        var ledger = AdjustmentLedger()
        ledger.days = [monday: .init(resting: 1700, activity: 300, weekly: .init(adjustment: weekly, burned: 2400, goal: 1900))]
        ledger.estimate = estimate
        ledger.hasHistory = true
        return ledger
    }

    func testSettledNumberIsKept() {
        var ledger = weeklyLedger(estimate: estimate(base: 600))
        XCTAssertTrue(ledger.moveToLearned(on: tuesday, isLearning: true, weeklyOffset: 400, weeks: 6))
        XCTAssertEqual(ledger.mode, .learned)
        let learned = ledger.adjustments(resting: 1700, isLearning: true, weeklyOffset: 400)[.learned]
        // The same 2,400 as before on an average day.
        XCTAssertEqual(learned?.burned(formula: 2000, resting: 1700), 2400)
        XCTAssertEqual(ledger.estimate?.averageBurn, 2400)
        XCTAssertEqual(ledger.days[monday]?.learned?.burned, 2400, "Finished days don't change")
        XCTAssertFalse(ledger.moveToLearned(on: tuesday, isLearning: true, weeklyOffset: 400, weeks: 6), "Only once")
    }

    func testNumberIsNotKeptWhenNewOffOrFarOff() {
        func base(isLearning: Bool = true, weeks: Int = 6, learned: Int = 600) -> Int? {
            var ledger = weeklyLedger(estimate: estimate(base: learned))
            XCTAssertTrue(ledger.moveToLearned(on: tuesday, isLearning: isLearning, weeklyOffset: 400, weeks: weeks))
            return ledger.carriedOver?.base
        }
        XCTAssertEqual(base(), 490)
        XCTAssertNil(base(weeks: 3))
        XCTAssertNil(base(isLearning: false))
        XCTAssertNil(base(learned: 750))
    }

    func testSettledNumberWaitsUntilItCanBeChecked() {
        var ledger = weeklyLedger(estimate: nil)
        XCTAssertFalse(ledger.moveToLearned(on: tuesday, isLearning: true, weeklyOffset: 400, weeks: 6))
        XCTAssertEqual(ledger.mode, .weekly)
        ledger.estimate = estimate(base: 600)
        ledger.hasHistory = false
        XCTAssertFalse(ledger.moveToLearned(on: tuesday, isLearning: true, weeklyOffset: 400, weeks: 6))
    }

    func testLearningGoesOnFromTheKeptNumber() throws {
        // Really burns 2,400, eats 2,000, and starts from a kept 2,300.
        let days = (0..<120).map { index in
            LearnedBurnEngine.Day(
                measured: (1700, 300), intake: 2000, digestion: 200,
                pounds: 180 - Double(index) * 400 / LearnedBurnEngine.caloriesPerPound
            )
        }
        func burn(after count: Int) throws -> Int {
            try XCTUnwrap(LearnedBurnEngine.estimate(
                for: tuesday, from: Array(days.prefix(60 + count)), startingAt: .init(index: 60, base: 390)
            )).averageBurn
        }
        XCTAssertEqual(try burn(after: 0), 2300)
        XCTAssertEqual(Double(try burn(after: 3)), 2300, accuracy: 25)
        XCTAssertEqual(Double(try burn(after: 60)), 2400, accuracy: 30)
    }

    func testSavedRecordFromAnOlderVersionStillLoads() throws {
        let old = #"{"mode":"learned","days":{},"switches":[],"setBurn":2400,"setBase":500,"wrongFoodDays":[],"weightShiftDays":[],"hasHistory":true}"#
        let ledger = try JSONDecoder().decode(AdjustmentLedger.self, from: Data(old.utf8))
        XCTAssertEqual(ledger.mode, .learned)
        XCTAssertNil(ledger.learnedAdjustment)
    }

    func testWidgetMatchesTheAdjustmentInUse() {
        let profile = BMRProfile(age: 30, sex: .male, heightFeet: 5, heightInches: 10, weightPounds: 180)
        var state = BackgroundWidgetRefreshService.StoredState()
        state.planningMode = .calorieBased
        state.calibrationState.calibrationOffsetCalories = 400
        state.adjustmentLedger.estimate = estimate(base: 500)
        let bmr = CalorieModelEngine.bmr(for: profile)!
        func burned() -> Int {
            BackgroundWidgetRefreshService.makeSnapshot(
                state: state, today: tuesday, profile: profile, activity: .init(steps: 0, distanceMeters: 0, workouts: [])
            ).burnedCalories
        }
        XCTAssertEqual(burned(), bmr + 400)
        state.adjustmentLedger.mode = .learned
        XCTAssertEqual(burned(), bmr + 500)
        state.calibrationState.isEnabled = false
        XCTAssertEqual(burned(), LearnedBurnEngine.startingAdjustment(resting: bmr).burned(formula: bmr, resting: bmr))
    }
}
