import XCTest
@testable import Calorie_Tracker

final class MealScheduleTests: XCTestCase {
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "America/New_York")!
        return result
    }

    private func date(_ minute: Int, day: Int = 30) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: minute / 60, minute: minute % 60))!
    }

    func testCutoffs() {
        let cases: [(Int, MealGroup)] = [
            (0, .snack), (239, .snack), (240, .breakfast), (659, .breakfast),
            (660, .lunch), (869, .lunch), (870, .snack), (989, .snack),
            (990, .dinner), (1229, .dinner), (1230, .snack), (1439, .snack)
        ]
        for (minute, expected) in cases {
            XCTAssertEqual(MealGroup.defaultForCurrentTime(date(minute), calendar: calendar), expected)
        }
        var central = calendar
        central.timeZone = TimeZone(identifier: "America/Chicago")!
        XCTAssertEqual(MealGroup.defaultForCurrentTime(date(990), calendar: central), .snack)
    }

    func testDailyVotes() {
        var archive: [String: [MealEntry]] = [:]
        func add(_ day: Int, _ group: MealGroup, minute: Int = 900) {
            let entry = MealEntry(id: UUID(), name: "Test", calories: 1, nutrientValues: [:],
                                  createdAt: date(minute, day: day), mealGroup: group)
            archive[String(format: "2026-12-%02d", day), default: []].append(entry)
        }
        func suggestion() -> MealGroup {
            MealGroup.suggested(for: date(900), archive: archive, calendar: calendar)
        }
        for _ in 1...6 { add(29, .lunch) }
        add(28, .lunch)
        add(27, .lunch)
        add(1, .lunch) // Outside the four-week window.
        add(25, .lunch, minute: 854)
        add(30, .lunch)
        XCTAssertEqual(suggestion(), .snack)
        add(26, .lunch, minute: 855)
        XCTAssertEqual(suggestion(), .lunch)
        add(24, .snack)
        XCTAssertEqual(suggestion(), .lunch)
        add(23, .snack)
        XCTAssertEqual(suggestion(), .snack)
    }
}
