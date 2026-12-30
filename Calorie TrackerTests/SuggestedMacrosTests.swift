import XCTest
@testable import Calorie_Tracker

@MainActor
final class SuggestedMacrosTests: XCTestCase {
    private func suggest(
        _ calories: Int, _ pounds: Double, _ inches: Int, _ aim: SuggestedMacros.Aim, age: Int = 35, active: Bool = false
    ) -> [Int] {
        let macros = SuggestedMacros(
            calories: calories, body: .init(age: age, heightInches: inches, pounds: pounds), aim: aim, isVeryActive: active
        )
        return [macros.protein, macros.fat, macros.carbs]
    }

    func testExamples() {
        XCTAssertEqual(suggest(1900, 180, 70, .lose), [130, 60, 210])
        XCTAssertEqual(suggest(1900, 260, 68, .lose), [145, 50, 220])
        XCTAssertEqual(suggest(2100, 150, 66, .maintain), [80, 70, 290])
        XCTAssertEqual(suggest(2900, 160, 70, .gain), [115, 95, 395])
    }

    func testVeryActiveGetsMoreProtein() {
        XCTAssertEqual(suggest(2600, 150, 66, .maintain, active: true)[0], 95)
    }

    func testTeensAndUnknownBodiesGetPercentages() {
        XCTAssertEqual(suggest(2000, 180, 70, .lose, age: 16), [100, 65, 255])
        let unknown = SuggestedMacros(calories: 2000, body: nil, aim: .lose)
        XCTAssertEqual([unknown.protein, unknown.fat, unknown.carbs], [100, 65, 255])
    }

    func testProteinGivesWayToCarbsOnLowCalories() {
        // 1.6 g per kg would be 145 g and leave 91 g of carbs.
        let low = suggest(1180, 260, 68, .lose)
        XCTAssertLessThan(low[0], 145)
        XCTAssertGreaterThanOrEqual(low[2], 100)
    }

    func testAddsUpAndStaysInRange() {
        for calories in stride(from: 1200, through: 4000, by: 50) {
            for pounds in stride(from: 100.0, through: 400, by: 25) {
                for aim in [SuggestedMacros.Aim.lose, .maintain, .gain] {
                    let goals = suggest(calories, pounds, 68, aim)
                    let name = "\(calories) cal, \(pounds) lb, \(aim): \(goals)"
                    XCTAssertLessThanOrEqual(abs(goals[0] * 4 + goals[1] * 9 + goals[2] * 4 - calories), 10, name)
                    XCTAssertLessThanOrEqual(Double(goals[0] * 4), Double(calories) * 0.35 + 10, name)
                    let fat = Double(goals[1] * 9)
                    XCTAssertTrue((Double(calories) * 0.2 - 23...Double(calories) * 0.35).contains(fat), name)
                }
            }
        }
    }

    func testOnlyMacrosAreSuggested() {
        let macros = SuggestedMacros(calories: 2000, body: nil, aim: .maintain)
        XCTAssertEqual(macros.goal(for: NetCarbs.key), macros.carbs - 30)
        XCTAssertNil(macros.goal(for: "mg_sodium"))
    }

    func testOnlyTrackedMacrosThatDifferAreSuggested() {
        let body = SuggestedMacros.Body(age: 35, heightInches: 70, pounds: 180)
        let suggested = SuggestedMacros(calories: 2000, body: body, aim: .lose)
        var goals = ["g_protein": 150, "g_fat": suggested.fat, "mg_sodium": 1500]
        let new = CanopySuggestedGoals(suggested, keys: ["g_protein", "g_fat", "mg_sodium"], goals: goals)
        XCTAssertEqual(new.changes.map(\.id), ["g_protein"])
        XCTAssertEqual(new.changes.first?.old, 150)
        XCTAssertEqual(new.changes.first?.new, suggested.protein)
        XCTAssertTrue(new.isWorthOffering)

        goals["g_protein"] = suggested.protein + 5
        XCTAssertFalse(CanopySuggestedGoals(suggested, keys: ["g_protein", "g_fat"], goals: goals).isWorthOffering)
    }
}
