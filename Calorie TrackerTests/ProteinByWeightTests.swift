import XCTest
@testable import Calorie_Tracker

@MainActor
final class ProteinByWeightTests: XCTestCase {
    private let goals = 10...400

    func testTurningItOnKeepsTheGoal() {
        for pounds in stride(from: 90.0, through: 420, by: 3.7) {
            for goal in stride(from: 50, through: 300, by: 5) {
                let rate = ProteinByWeight.rate(goal: goal, pounds: pounds)
                guard ProteinByWeight.range.contains(rate), rate != ProteinByWeight.range.upperBound else { continue }
                XCTAssertEqual(ProteinByWeight.goal(rate: rate, pounds: pounds, in: goals), goal, "\(goal) g at \(pounds) lb")
                XCTAssertEqual(ProteinByWeight.goal(goal, following: pounds, rate: rate, in: goals), goal)
            }
        }
    }

    func testGoalMovesWithWeight() {
        let rate = ProteinByWeight.rate(goal: 150, pounds: 178)
        XCTAssertEqual(ProteinByWeight.text(rate), "0.84 g per pound")
        XCTAssertEqual(ProteinByWeight.goal(150, following: 165, rate: rate, in: goals), 139)
        XCTAssertEqual(ProteinByWeight.goal(150, following: 190, rate: rate, in: goals), 160)
    }

    func testGoalDoesNotFlipBackAndForth() {
        // One gram per pound, with weight wavering around the half pound where rounding would change.
        var goal = 180
        for pounds in [179.6, 179.4, 179.6, 179.4, 179.3] {
            goal = ProteinByWeight.goal(goal, following: pounds, rate: 1000, in: goals)
            XCTAssertEqual(goal, 180)
        }
        XCTAssertEqual(ProteinByWeight.goal(goal, following: 179.2, rate: 1000, in: goals), 179)
    }

    func testGoalStaysInRange() {
        XCTAssertEqual(ProteinByWeight.goal(rate: 2500, pounds: 300, in: goals), 400)
        XCTAssertEqual(ProteinByWeight.goal(390, following: 300, rate: 2500, in: goals), 400)
        XCTAssertEqual(ProteinByWeight.rate(goal: 400, pounds: 100), 2500)
        XCTAssertEqual(ProteinByWeight.rate(goal: 150, pounds: 0), 100)
    }

    func testItIsPartOfABackup() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ProteinByWeightTests"))
        defer { defaults.removePersistentDomain(forName: "ProteinByWeightTests") }
        defaults.set(843, forKey: ProteinByWeight.key)
        XCTAssertEqual(LogBackup(defaults: defaults).restored(onto: LogBackup()).result.numbers[ProteinByWeight.key], 843)
    }
}
