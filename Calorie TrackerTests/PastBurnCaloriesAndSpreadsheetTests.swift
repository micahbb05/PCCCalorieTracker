import XCTest
@testable import Calorie_Tracker

@MainActor
final class PastBurnCaloriesAndSpreadsheetTests: XCTestCase {

    // MARK: - What a past day burned

    private func sum(_ burn: CanopyDayBurn) -> Int { burn.resting + burn.walking + burn.exercise + burn.adjustment }

    func testTrackedDayUsesItsOwnPartsAndAddsUp() {
        let day = AdjustmentLedger.Day(resting: 1690, activity: 612)
        let burn = CanopyDayBurn(total: 2252, resting: 1800, tracked: day, offset: -50, exercise: 398, walking: 300)
        XCTAssertEqual([burn.resting, burn.walking, burn.exercise, burn.adjustment], [1690, 214, 398, -50])
        XCTAssertEqual(sum(burn), 2252)
    }

    func testUntrackedDayLeavesTheRestToResting() {
        let burn = CanopyDayBurn(total: 2300, resting: 1700, tracked: nil, offset: 0, exercise: 400, walking: 220)
        XCTAssertEqual([burn.resting, burn.walking, burn.exercise, burn.adjustment], [1680, 220, 400, 0])
    }

    func testActivityHealthCannotExplainIsStillShown() {
        let burn = CanopyDayBurn(total: 2500, resting: 1700, tracked: nil, offset: 0, exercise: 100, walking: nil)
        XCTAssertEqual([burn.resting, burn.walking, burn.exercise, burn.adjustment], [1700, 700, 100, 0])
    }

    /// A total set another way, such as from weigh-ins, must not turn into a strange resting number.
    func testPartsAlwaysAddUpToTheSavedTotal() {
        for total in [900, 1700, 1702, 2600, 4000] {
            for walking in [nil, 0, 250] {
                for tracked in [nil, AdjustmentLedger.Day(resting: 1650, activity: 90)] {
                    let burn = CanopyDayBurn(total: total, resting: 1700, tracked: tracked, offset: 40, exercise: 300, walking: walking)
                    XCTAssertEqual(sum(burn), total)
                    XCTAssertGreaterThanOrEqual(burn.resting, 1445)
                    XCTAssertGreaterThanOrEqual(burn.walking, 0)
                }
            }
        }
    }

    func testGoalText() {
        XCTAssertEqual(CanopyDayBurn.goalText(goal: 1802, burned: 2302, goalType: .deficit), "500 below")
        XCTAssertEqual(CanopyDayBurn.goalText(goal: 2400, burned: 2300, goalType: .surplus), "100 above")
        XCTAssertEqual(CanopyDayBurn.goalText(goal: 2300, burned: 2300, goalType: .deficit), "the same")
        XCTAssertNil(CanopyDayBurn.goalText(goal: 1800, burned: 2300, goalType: .fixed))
    }

    // MARK: - Typed calories

    func testReadsCaloriesTypedWithAFood() {
        let cases: [(String, String, Int, Int?)] = [
            ("latte 190 cal", "Latte", 190, nil), ("Latte, 190 calories", "Latte", 190, nil), ("190cal latte", "Latte", 190, nil),
            ("muffin 410 cal 6g protein", "Muffin", 410, 6), ("muffin 6 g protein 410 kcal", "Muffin", 410, 6),
            ("20g protein bar 210 cal", "20g Protein Bar", 210, nil), ("bowl of rice with 1,150 cals", "Bowl of Rice", 1150, nil),
            ("2 eggs 140 cal", "2 Eggs", 140, nil), ("350", "Quick calories", 350, nil), ("350 cal", "Quick calories", 350, nil),
            ("McDonald's fries 320 cal", "McDonald's fries", 320, nil),
        ]
        for (text, name, calories, protein) in cases {
            let food = CanopyTypedCalories(text)?.asFood
            XCTAssertEqual(food?.name, name, text)
            XCTAssertEqual(food.map { CanopyPortion($0).calories }, calories, text)
            XCTAssertEqual(food?.nutrients["g_protein"], protein.map(Double.init), text)
        }
    }

    func testOtherTextIsNotCalories() {
        for text in ["latte", "2 eggs", "chicken 200 g", "7", "7 up", "0 cal", "0", "calzone", "3 calzones", "low cal bread", "12345", "chicken 200", ""] {
            XCTAssertNil(CanopyTypedCalories(text), text)
        }
        XCTAssertEqual(CanopyTypedCalories.words(in: "latte 190 cal"), "latte")
        XCTAssertEqual(CanopyTypedCalories.words(in: "350"), "350")
        XCTAssertEqual(CanopyTypedCalories.words(in: "8 oz salmon"), "8 oz salmon")
        XCTAssertEqual(CanopyCommonSearch.words(in: "latte 190 cal"), "latte")
    }

    func testTypedFoodStaysTheSameFood() {
        XCTAssertEqual(CanopyTypedCalories("latte 190 cal")?.asFood.id, CanopyTypedCalories("Latte 190 calories")?.asFood.id)
        XCTAssertNotEqual(CanopyTypedCalories("latte 190 cal")?.asFood.id, CanopyTypedCalories("latte 200 cal")?.asFood.id)
    }

    // MARK: - Spreadsheet

    private func entry(_ name: String, _ calories: Int, _ nutrients: [String: Int], amount: Double?, unit: String?, at time: Double) -> MealEntry {
        MealEntry(
            id: UUID(), name: name, calories: calories, nutrientValues: nutrients, servingAmount: amount, servingUnit: unit,
            createdAt: Date(timeIntervalSince1970: time), mealGroup: .lunch, timeZoneOffset: 0
        )
    }

    func testSpreadsheetHasOneRowForEachFood() {
        let log = [
            "2026-12-24": [entry("Oats", 150, ["g_protein": 5], amount: nil, unit: nil, at: 1_798_110_000)],
            "2026-12-23": [
                entry("Soup, \"spicy\"\nred", 1200, ["g_fiber": 4, "g_protein": 9], amount: 1234.567, unit: "g", at: 1_798_036_500),
                entry("=1+1", 80, [:], amount: 0.5, unit: "cup", at: 1_798_036_440),
            ],
        ]
        XCTAssertEqual(
            FoodSpreadsheet.csv(log, tracked: ["g_protein", "g_carbs"]),
            [
                "Date,Time,Meal,Food,Amount,Unit,Calories,Protein (g),Fiber (g)",
                "2026-12-23,14:34,Lunch,'=1+1,0.5,cup,80,,",
                "2026-12-23,14:35,Lunch,\"Soup, \"\"spicy\"\"\nred\",1234.57,g,1200,9,4",
                "2026-12-24,11:00,Lunch,Oats,,,150,5,",
                "",
            ].joined(separator: "\r\n")
        )
        XCTAssertEqual(FoodSpreadsheet.data(log, tracked: []).prefix(3), Data([0xEF, 0xBB, 0xBF]))
    }

    func testSpreadsheetWorksOutNetCarbs() {
        let bar = entry("Bar", 200, ["g_carbs": 20, "g_fiber": 9, NetCarbs.fiberOutsideCarbs: 9], amount: 1, unit: "bar", at: 1_798_110_000)
        XCTAssertEqual(
            FoodSpreadsheet.csv(["2026-12-24": [bar]], tracked: ["g_net_carbs", "g_carbs"]),
            "Date,Time,Meal,Food,Amount,Unit,Calories,Net Carbs (g),Carbs (g),Fiber (g)\r\n2026-12-24,11:00,Lunch,Bar,1,bar,200,20,20,9\r\n"
        )
    }
}
