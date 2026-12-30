import XCTest
@testable import Calorie_Tracker

@MainActor
final class SuggestedMacrosTests: XCTestCase {
    private func suggest(
        _ calories: Int, _ pounds: Double, _ inches: Int, age: Int = 35
    ) -> [Int] {
        let macros = SuggestedMacros(
            calories: calories, body: .init(age: age, heightInches: inches, pounds: pounds)
        )
        return [macros.protein, macros.fat, macros.carbs]
    }

    func testExamples() {
        XCTAssertEqual(suggest(2250, 140, 68), [125, 65, 290])
        XCTAssertEqual(suggest(2900, 160, 70), [145, 80, 400])
        XCTAssertEqual(suggest(1900, 180, 70), [160, 45, 215])
        // Protein stops rising with weight past a BMI of 25.
        XCTAssertEqual(suggest(1900, 260, 68), [150, 50, 215])
    }

    func testTeensAndUnknownBodiesGetPercentages() {
        XCTAssertEqual(suggest(2000, 180, 70, age: 16), [100, 55, 275])
        let unknown = SuggestedMacros(calories: 2000, body: nil)
        XCTAssertEqual([unknown.protein, unknown.fat, unknown.carbs], [100, 55, 275])
    }

    func testProteinGivesWayToCarbsOnLowCalories() {
        // 2 g per kg would be 150 g and leave 86 g of carbs.
        let low = suggest(1180, 260, 68)
        XCTAssertLessThan(low[0], 150)
        XCTAssertGreaterThanOrEqual(low[2], 100)
    }

    func testAddsUpAndStaysInRange() {
        for calories in stride(from: 1200, through: 4000, by: 50) {
            for pounds in stride(from: 100.0, through: 400, by: 25) {
                let goals = suggest(calories, pounds, 68)
                let name = "\(calories) cal, \(pounds) lb: \(goals)"
                XCTAssertLessThanOrEqual(abs(goals[0] * 4 + goals[1] * 9 + goals[2] * 4 - calories), 10, name)
                XCTAssertLessThanOrEqual(Double(goals[0] * 4), Double(calories) * 0.35 + 10, name)
                let fat = Double(goals[1] * 9)
                XCTAssertTrue((Double(calories) * 0.2 - 23...Double(calories) * 0.35).contains(fat), name)
            }
        }
    }

    func testOnlyMacrosAreSuggested() {
        let macros = SuggestedMacros(calories: 2000, body: nil)
        XCTAssertEqual(macros.goal(for: NetCarbs.key), macros.carbs - 30)
        XCTAssertNil(macros.goal(for: "mg_sodium"))
    }

    func testOnlyTrackedMacrosThatDifferAreSuggested() {
        let body = SuggestedMacros.Body(age: 35, heightInches: 70, pounds: 180)
        let suggested = SuggestedMacros(calories: 2000, body: body)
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
