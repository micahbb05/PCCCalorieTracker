import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyArcSplitTests: XCTestCase {
    func testStaysOneColorUpToGoal() {
        for type in ContentView.GoalType.allCases {
            XCTAssertEqual(CanopyArcSplit(eaten: 0, goal: 2100, burned: 2600, goalType: type), .none)
            XCTAssertEqual(CanopyArcSplit(eaten: 2100, goal: 2100, burned: 2600, goalType: type), .none)
            XCTAssertEqual(CanopyArcSplit(eaten: 2500, goal: nil, burned: 2600, goalType: type), .none)
        }
    }

    func testDeficitTurnsAtBurned() {
        let under = CanopyArcSplit(eaten: 2400, goal: 2100, burned: 2600, goalType: .deficit)
        XCTAssertEqual(under.goalEnd, 0.875, accuracy: 0.0001)
        XCTAssertFalse(under.isWellOver)

        let over = CanopyArcSplit(eaten: 2800, goal: 2100, burned: 2450, goalType: .deficit)
        XCTAssertEqual(over.goalEnd, 0.75, accuracy: 0.0001)
        XCTAssertEqual(over.slightEnd, 0.875, accuracy: 0.0001)
    }

    func testMaintenanceAllowsSeventyFive() {
        let slight = CanopyArcSplit(eaten: 2475, goal: 2400, burned: 2400, goalType: .fixed)
        XCTAssertTrue(slight.isOverGoal)
        XCTAssertFalse(slight.isWellOver)
        XCTAssertTrue(CanopyArcSplit(eaten: 2476, goal: 2400, burned: 2400, goalType: .fixed).isWellOver)
    }

    func testMaintenanceBelowBurnedIsNeverWellOverUntilBurned() {
        XCTAssertFalse(CanopyArcSplit(eaten: 2600, goal: 2200, burned: 2600, goalType: .fixed).isWellOver)
        XCTAssertTrue(CanopyArcSplit(eaten: 2601, goal: 2200, burned: 2600, goalType: .fixed).isWellOver)
    }

    func testSurplusIgnoresBurnedUntilPastGoal() {
        XCTAssertEqual(CanopyArcSplit(eaten: 2800, goal: 2900, burned: 2600, goalType: .surplus), .none)
        XCTAssertFalse(CanopyArcSplit(eaten: 2975, goal: 2900, burned: 2600, goalType: .surplus).isWellOver)
        XCTAssertTrue(CanopyArcSplit(eaten: 2976, goal: 2900, burned: 2600, goalType: .surplus).isWellOver)
    }
}
