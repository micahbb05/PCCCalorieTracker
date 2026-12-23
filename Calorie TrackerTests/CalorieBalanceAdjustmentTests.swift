import XCTest
@testable import Calorie_Tracker

final class CalorieBalanceAdjustmentTests: XCTestCase {
    private func reduced(_ balance: Int, to magnitude: Int) -> CalorieBalanceState {
        var state = CalorieBalanceState.default
        state.remainingBalanceCalories = balance
        state.lastObservedDayIdentifier = "2026-12-21"
        state.reduceBalance(toMagnitude: magnitude)
        return state
    }

    func testKeepsPartOfBalanceAndLowersDailyAmount() {
        let state = reduced(800, to: 400)
        XCTAssertEqual(state.remainingBalanceCalories, 400)
        XCTAssertEqual(state.dailyAdjustmentCalories, 57)
    }

    func testKeepsDirectionForCredit() {
        let state = reduced(-800, to: 400)
        XCTAssertEqual(state.remainingBalanceCalories, -400)
        XCTAssertEqual(state.dailyAdjustmentCalories, -57)
    }

    func testStaysBetweenZeroAndCurrentBalance() {
        XCTAssertEqual(reduced(800, to: 900).remainingBalanceCalories, 800)
        XCTAssertEqual(reduced(800, to: -50).remainingBalanceCalories, 0)
        XCTAssertEqual(reduced(800, to: 0).dailyAdjustmentCalories, 0)
    }

    func testDoesNotForgetTheLastCountedDay() {
        XCTAssertEqual(reduced(800, to: 400).lastObservedDayIdentifier, "2026-12-21")
    }
}
