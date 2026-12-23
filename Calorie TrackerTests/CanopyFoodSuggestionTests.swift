import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyFoodSuggestionTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private var now: Date {
        // Monday at midnight
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 21))!
    }

    private func day(_ age: Int) -> Date {
        calendar.date(byAdding: .day, value: -age, to: now)!
    }

    private func food(_ name: String, hour: Int = 0, meal: MealGroup = .snack) -> MealEntry {
        MealEntry(id: UUID(), name: name, calories: 100, nutrientValues: [:],
                  createdAt: now.addingTimeInterval(Double(hour * 3600)), mealGroup: meal)
    }

    private func rank(_ days: [Int: [MealEntry]]) -> [String] {
        let history = Dictionary(uniqueKeysWithValues: days.map { (day($0.key), $0.value) })
        let ranked = CanopyFoodSuggestions.rankedNames(now: now, calendar: calendar) { history[$0] ?? [] }
        return ranked[.snack] ?? []
    }

    func testCurrentRoutineOutranksMoreFrequentPastRoutine() {
        var days: [Int: [MealEntry]] = [:]
        for age in 18...23 { days[age] = [food("Older")] }
        for age in 30...100 { days[age] = [food("Retired")] }
        for age in 1...3 { days[age] = [food("New")] }
        XCTAssertEqual(rank(days), ["new", "older"])
    }

    func testFrequencyAndStableTies() {
        let foods = [food("Apple"), food("Banana"), food("Yogurt")]
        XCTAssertEqual(rank([1: foods, 2: foods, 3: [food("Yogurt")]]), ["yogurt", "apple", "banana"])
    }

    func testOnlyDistinctRecentDaysWithinMealCount() {
        let foods = [food("Tea"), food("TEA"), food("Manual entry")]
        XCTAssertEqual(rank([0: foods, 1: [food("Tea", meal: .lunch), food("Manual entry")],
                             42: [food("Tea")], -1: [food("Tea")]]), [])
    }

    func testTimeProximityWrapsAtMidnight() {
        let foods = [food("Afternoon", hour: 15), food("Late", hour: 23)]
        XCTAssertEqual(rank([1: foods, 2: foods]), ["late", "afternoon"])
    }

    func testWeeklyRoutineCanBeatSlightlyNewerLogs() {
        let monday = [food("Monday")]
        let tuesday = [food("Tuesday")]
        XCTAssertEqual(rank([7: monday, 14: monday, 6: tuesday, 13: tuesday]), ["monday", "tuesday"])
    }
}
