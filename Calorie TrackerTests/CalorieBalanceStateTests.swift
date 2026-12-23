import XCTest
@testable import Calorie_Tracker

final class CalorieBalanceStateTests: XCTestCase {
    // Burned 2,000 with a planned 200 calorie deficit.
    private func contribution(consumed: Int, isCutting: Bool = true) -> Int {
        CalorieBalanceState.completedDayContribution(
            consumed: consumed, goal: 1_800, burned: 2_000, isCutting: isCutting
        )
    }

    func testCutIgnoresDaysAtOrUnderBurned() {
        for consumed in [0, 1_500, 1_800, 1_900, 2_000] {
            XCTAssertEqual(contribution(consumed: consumed), 0, "consumed \(consumed)")
        }
    }

    func testCutBalancesOnlyCaloriesOverBurned() {
        XCTAssertEqual(contribution(consumed: 2_100), 100)
    }

    func testOtherGoalsStillBalanceAgainstGoal() {
        XCTAssertEqual(contribution(consumed: 1_900, isCutting: false), 100)
        XCTAssertEqual(contribution(consumed: 1_700, isCutting: false), -100)
    }

    func testCutPaysDownBalanceAndNeverCarriesCredit() {
        XCTAssertEqual(CalorieBalanceState.proposedBalance(
            remaining: 700, appliedAdjustment: 100, contribution: 0, isCutting: true), 600)
        XCTAssertEqual(CalorieBalanceState.proposedBalance(
            remaining: -700, appliedAdjustment: -100, contribution: 100, isCutting: true), 100)
        XCTAssertEqual(CalorieBalanceState.proposedBalance(
            remaining: -700, appliedAdjustment: -100, contribution: 0, isCutting: false), -600)
    }

    func testDailyAdjustmentStaysWithinBounds() {
        let expected = [0: 0, 49: 0, 50: 50, 300: 50, 500: 71, 750: 100, 2_100: 100]
        for (balance, adjustment) in expected {
            XCTAssertEqual(CalorieBalanceState.dailyAdjustment(for: balance), adjustment, "balance \(balance)")
            XCTAssertEqual(CalorieBalanceState.dailyAdjustment(for: -balance), -adjustment, "balance \(-balance)")
        }
    }

    func testOnTargetDaysPayOffBalanceWithoutAdjustmentRising() {
        for start in 0...CalorieBalanceState.maximumBalance {
            var remaining = start
            var previous = Int.max
            var days = 0
            while case let adjustment = CalorieBalanceState.dailyAdjustment(for: remaining), adjustment != 0 {
                XCTAssertLessThanOrEqual(adjustment, previous, "start \(start)")
                previous = adjustment
                remaining -= adjustment
                days += 1
            }
            XCTAssertTrue((0..<50).contains(remaining), "start \(start)")
            XCTAssertEqual(CalorieBalanceState.estimatedDays(for: start), days)
        }
        XCTAssertEqual(CalorieBalanceState.estimatedDays(for: 500), 9)
        XCTAssertEqual(CalorieBalanceState.estimatedDays(for: -500), 9)
    }

    func testBalanceIsCapped() {
        XCTAssertEqual(CalorieBalanceState.cappedBalance(2_500).balance, 2_100)
        XCTAssertEqual(CalorieBalanceState.cappedBalance(2_500).dropped, 400)
        XCTAssertEqual(CalorieBalanceState.cappedBalance(-2_500).balance, -2_100)
        XCTAssertEqual(CalorieBalanceState.cappedBalance(1_500).dropped, 0)
    }

    func testDecodesSavedStateWithOldWindowField() throws {
        let json = #"{"isEnabled":true,"remainingBalanceCalories":700,"activeWindowDays":10}"#
        let state = try JSONDecoder().decode(CalorieBalanceState.self, from: Data(json.utf8))
        XCTAssertEqual(state.remainingBalanceCalories, 700)
        XCTAssertEqual(state.dailyAdjustmentCalories, 100)
    }
}
