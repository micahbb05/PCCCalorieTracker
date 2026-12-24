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

    func testSwitchingReplacesDaysAndBalanceAndSwitchingBackRestoresThem() {
        var ledger = ledger()
        var burned = [monday: 2500, tuesday: 2500, "2026-12-01": 2222]
        var goals = [monday: 2000, tuesday: 2000]
        var offsets = [monday: 400, tuesday: 400]
        var balance = CalorieBalanceState.default
        balance.isEnabled = true
        balance.remainingBalanceCalories = 300
        var other = CalorieBalanceState.default
        other.remainingBalanceCalories = 700
        ledger.otherBalance = other
        var correction: CompletedDayCorrection?
        let before = (burned, goals, offsets, balance)

        ledger.switchMode(burned: &burned, goals: &goals, offsets: &offsets, balance: &balance, correction: &correction)
        XCTAssertEqual(ledger.mode, .learned)
        XCTAssertEqual(burned, [monday: 2480, tuesday: 2480, "2026-12-01": 2222])
        XCTAssertEqual(goals, [monday: 1980, tuesday: 1980])
        // The weekly method still finds what the formulas gave.
        XCTAssertEqual(burned[monday]! - offsets[monday]!, 2100)
        XCTAssertEqual(balance.remainingBalanceCalories, 700)
        XCTAssertTrue(balance.isEnabled)

        ledger.switchMode(burned: &burned, goals: &goals, offsets: &offsets, balance: &balance, correction: &correction)
        XCTAssertEqual(burned, before.0)
        XCTAssertEqual(goals, before.1)
        XCTAssertEqual(offsets, before.2)
        XCTAssertEqual(balance, before.3)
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
        XCTAssertNil(LearnedBurnEngine.estimate(for: tuesday, from: Array(days.prefix(10))))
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

    func testWidgetUsesTheLearnedMethodWhenItIsInUse() {
        let profile = BMRProfile(age: 30, sex: .male, heightFeet: 5, heightInches: 10, weightPounds: 180)
        var state = BackgroundWidgetRefreshService.StoredState()
        state.planningMode = .calorieBased
        state.calibrationState.calibrationOffsetCalories = 400
        state.adjustmentLedger.setBase = 500
        let bmr = CalorieModelEngine.bmr(for: profile)!
        func burned() -> Int {
            BackgroundWidgetRefreshService.makeSnapshot(
                state: state, today: tuesday, profile: profile, activity: .init(steps: 0, distanceMeters: 0, workouts: [])
            ).burnedCalories
        }
        XCTAssertEqual(burned(), bmr + 400)
        state.adjustmentLedger.mode = .learned
        XCTAssertEqual(burned(), bmr + 500)
    }
}
