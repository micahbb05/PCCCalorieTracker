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
                                  createdAt: date(minute, day: day), mealGroup: group,
                                  timeZoneOffset: -5 * 3600)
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

    /// Afternoon snacks logged in Central must not turn early dinners into snacks after flying east.
    func testVotesUseTheTimeWhereFoodWasLogged() {
        func archive(offset: Int?) -> [String: [MealEntry]] {
            Dictionary(uniqueKeysWithValues: (20...29).map { day in
                // 5:08 PM Eastern, which is 4:08 PM Central.
                (String(format: "2026-12-%02d", day), [MealEntry(
                    id: UUID(), name: "Test", calories: 1, nutrientValues: [:],
                    createdAt: date(1028, day: day), mealGroup: .snack, timeZoneOffset: offset
                )])
            })
        }
        func suggestion(_ minute: Int, _ offset: Int?) -> MealGroup {
            MealGroup.suggested(for: date(minute), archive: archive(offset: offset), calendar: calendar)
        }
        XCTAssertEqual(suggestion(1028, -6 * 3600), .dinner)
        XCTAssertEqual(suggestion(1028, -5 * 3600), .snack)
        // Older logs have no time zone, so they don't vote.
        XCTAssertEqual(suggestion(1028, nil), .dinner)
    }

    func testNextFoodsFollowTheMealJustLogged() {
        func current(_ minute: Int, after logs: [(Int, MealGroup)], day: Int = 30) -> MealGroup {
            let entries = logs.map { logged, meal in
                MealEntry(id: UUID(), name: "Test", calories: 1, nutrientValues: [:],
                          createdAt: date(logged, day: day), mealGroup: meal, timeZoneOffset: -5 * 3600)
            }
            return MealGroup.current(for: date(minute), archive: [String(format: "2026-12-%02d", day): entries], calendar: calendar)
        }
        XCTAssertEqual(current(900, after: []), .snack)
        // A late lunch, one food at a time, until half an hour passes.
        XCTAssertEqual(current(905, after: [(900, .lunch)]), .lunch)
        XCTAssertEqual(current(929, after: [(900, .lunch)]), .lunch)
        XCTAssertEqual(current(930, after: [(900, .lunch)]), .snack)
        XCTAssertEqual(current(945, after: [(900, .lunch), (920, .lunch)]), .lunch)
        // Lunch that runs past its usual end.
        XCTAssertEqual(current(880, after: [(865, .lunch)]), .lunch)
        // The latest one counts, whatever order they are in.
        XCTAssertEqual(current(1300, after: [(1295, .lunch), (1290, .breakfast)]), .lunch)
        // A snack carries on for ten minutes only, even into dinner time.
        XCTAssertEqual(current(994, after: [(985, .snack)]), .snack)
        XCTAssertEqual(current(995, after: [(985, .snack)]), .dinner)
        XCTAssertEqual(current(1009, after: [(1000, .snack)]), .snack)
        XCTAssertEqual(current(1010, after: [(1000, .snack)]), .dinner)
        // Logged after the time asked about, or on another day.
        XCTAssertEqual(current(900, after: [(905, .lunch)]), .snack)
        XCTAssertEqual(current(900, after: [(895, .lunch)], day: 29), .snack)
    }

    func testOldEntriesStayUnchanged() throws {
        let old = MealEntry(id: UUID(), name: "Test", calories: 1, nutrientValues: [:],
                            createdAt: date(1028), mealGroup: .snack, timeZoneOffset: nil)
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("timeZoneOffset"))
        XCTAssertEqual(try JSONDecoder().decode(MealEntry.self, from: data), old)

        let new = MealEntry(id: UUID(), name: "Test", calories: 1, nutrientValues: [:],
                            createdAt: date(1028), mealGroup: .snack)
        XCTAssertNotNil(new.timeZoneOffset)
        XCTAssertEqual(try JSONDecoder().decode(MealEntry.self, from: JSONEncoder().encode(new)), new)
    }
}
