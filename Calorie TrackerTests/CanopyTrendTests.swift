import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyTrendTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func days(_ values: [(eaten: Int, burned: Int)]) -> [ContentView.CalorieGraphPoint] {
        let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 2))!
        return values.enumerated().map { index, value in
            ContentView.CalorieGraphPoint(
                dayIdentifier: "day\(index)", date: calendar.date(byAdding: .day, value: index, to: start)!,
                calories: value.eaten, goal: 2000, burned: value.burned
            )
        }
    }

    // MARK: Calorie trends

    func testSkipsDaysWithNothingLogged() {
        let trend = CanopyTrend(days: days([(1800, 2400), (0, 2200), (2000, 2300)]), range: .sevenDays, calendar: calendar)
        XCTAssertEqual(trend.dates.count, 3)
        XCTAssertEqual(trend.points.map(\.slot), [0, 2])
        XCTAssertEqual(trend.eaten, 1900)
        XCTAssertEqual(trend.burned, 2350)
        XCTAssertEqual(trend.nearest(to: 0.8), 0)
        XCTAssertEqual(trend.nearest(to: 9), 1)
    }

    func testNothingLogged() {
        let trend = CanopyTrend(days: days([(0, 2200)]), range: .sevenDays, calendar: calendar)
        XCTAssertNil(trend.eaten)
        XCTAssertNil(trend.nearest(to: 0))
        XCTAssertTrue(trend.bands.isEmpty)
    }

    func testShadingSplitsWhereTheLinesCross() {
        let trend = CanopyTrend(days: days([(1800, 2000), (2300, 2000), (2100, 2000)]), range: .sevenDays, calendar: calendar)
        XCTAssertEqual(trend.bands.map(\.isAbove), [false, true, true])
        XCTAssertEqual(trend.bands[0].corners.last, CGPoint(x: 0.4, y: 2000))
        XCTAssertEqual(trend.bands[1].corners.last, CGPoint(x: 0.4, y: 2000))
    }

    // MARK: Nutrients

    private func trend(_ key: String, _ amounts: [Int], goal: Int) -> CanopyNutrientTrend {
        CanopyNutrientTrend.trends(
            for: [NutrientCatalog.definition(for: key)],
            days: days(amounts.map { ($0 == 0 ? 0 : 2000, 2200) }), range: .sevenDays, calendar: calendar,
            goal: { _, _ in goal }, totals: { [key: amounts[Int($0.dropFirst(3))!]] }
        )[0]
    }

    func testNutrientAveragesOnlyLoggedDays() {
        let protein = trend("g_protein", [160, 0, 130], goal: 150)
        XCTAssertEqual(protein.average, 145)
        XCTAssertEqual(protein.bars.map(\.amount), [160, nil, 130])
        XCTAssertEqual(protein.summary, "Reached on 1 of 2 days")
    }

    func testLimitsCountDaysUnderGoal() {
        XCTAssertEqual(trend("mg_sodium", [2300, 2000, 2600], goal: 2300).summary, "Within goal on 2 of 3 days")
        XCTAssertFalse(trend("mg_vitamin_c", [90], goal: 90).isLimit)
    }

    func testNoNutrientsWithoutFood() {
        XCTAssertTrue(CanopyNutrientTrend.trends(
            for: [NutrientCatalog.definition(for: "g_protein")], days: days([(0, 2000)]), range: .sevenDays,
            calendar: calendar, goal: { _, _ in 150 }, totals: { _ in [:] }
        ).isEmpty)
    }

    // MARK: Body details

    func testEmptyBodyDetailsAreNotAProblem() {
        let empty = CanopyBodyNote.note(age: 0, feet: 0, inches: 0, weight: 0)
        XCTAssertEqual(empty?.text, "Add your age, height, and weight.")
        XCTAssertEqual(empty?.isProblem, false)
        XCTAssertEqual(CanopyBodyNote.note(age: 30, feet: 5, inches: 0, weight: 0)?.text, "Add your weight.")
        XCTAssertEqual(CanopyBodyNote.note(age: 7, feet: 0, inches: 0, weight: 0)?.isProblem, true)
        XCTAssertEqual(CanopyBodyNote.note(age: 30, feet: 5, inches: 14, weight: 170)?.isProblem, true)
        XCTAssertNil(CanopyBodyNote.note(age: 30, feet: 5, inches: 0, weight: 170))
    }
}
