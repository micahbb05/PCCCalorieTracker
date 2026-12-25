import XCTest
@testable import Calorie_Tracker

@MainActor
final class SmallFixesTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    private func entry(_ amount: Double?, _ unit: String?, at date: Date = Date(), meal: MealGroup = .lunch) -> MealEntry {
        MealEntry(
            id: UUID(), name: "Food", calories: 100, nutrientValues: [:], servingAmount: amount, servingUnit: unit,
            createdAt: date, mealGroup: meal,
            // Otherwise it takes the zone of the computer running the tests.
            timeZoneOffset: calendar.timeZone.secondsFromGMT(for: date)
        )
    }

    private func reminders(at hour: Int, delivered: Set<MealGroup> = [], loggedToday: Bool = false) throws -> [SmartMealReminderService.ReminderTarget] {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: hour)))
        var archive: [String: [MealEntry]] = [:]
        for offset in 1...6 {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -offset, to: now))
            let lunch = try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day))
            archive[String(format: "2026-12-%02d", 23 - offset)] = [entry(1, "serving", at: lunch)]
        }
        if loggedToday { archive["2026-12-23"] = [entry(1, "serving", at: now)] }
        return SmartMealReminderService.reminderTargets(
            now: now, calendar: calendar, dailyEntryArchive: archive, todayDayIdentifier: "2026-12-23", deliveredToday: delivered
        )
    }

    func testRemindersCoverDaysTheAppIsNotOpened() throws {
        let targets = try reminders(at: 9)
        XCTAssertEqual(targets.count, SmartMealReminderService.daysAhead + 1)
        XCTAssertEqual(targets.first?.dayIdentifier, "2026-12-23")
        for target in targets {
            XCTAssertEqual(calendar.dateComponents([.hour, .minute], from: target.fireDate), DateComponents(hour: 12, minute: 30))
        }
    }

    func testNoSecondReminderTheSameDay() throws {
        XCTAssertEqual(try reminders(at: 14, delivered: [.lunch]).first?.dayIdentifier, "2026-12-24")
        XCTAssertEqual(try reminders(at: 9, loggedToday: true).first?.dayIdentifier, "2026-12-24")
    }

    /// Reminders from Wednesday, December 23, with four weeks of history. `log` gives each past day's meals.
    private func reminders(
        at hour: Int = 6, today: [MealEntry] = [], log: (_ weekday: Int, _ day: Date) throws -> [MealEntry]
    ) throws -> [SmartMealReminderService.ReminderTarget] {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: hour)))
        var archive = ["2026-12-23": today]
        for offset in 1...28 {
            let day = calendar.startOfDay(for: try XCTUnwrap(calendar.date(byAdding: .day, value: -offset, to: now)))
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
            let id = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            archive[id] = try log(parts.weekday!, day)
        }
        return SmartMealReminderService.reminderTargets(
            now: now, calendar: calendar, dailyEntryArchive: archive, todayDayIdentifier: "2026-12-23", deliveredToday: []
        )
    }

    private func at(_ hour: Int, _ minute: Int = 0, on day: Date) throws -> Date {
        try XCTUnwrap(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day))
    }

    private func hours(_ targets: [SmartMealReminderService.ReminderTarget]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: targets.map { ($0.dayIdentifier, calendar.component(.hour, from: $0.fireDate)) })
    }

    func testWeekendsAndSingleWeekdaysHaveTheirOwnReminderTimes() throws {
        let targets = try reminders { weekday, day in
            // Later on weekends, and much later on Mondays.
            let hour = [1, 7].contains(weekday) ? 10 : weekday == 2 ? 13 : 8
            return [entry(1, "serving", at: try at(hour, on: day), meal: .breakfast)]
        }
        let hours = self.hours(targets)
        XCTAssertEqual(hours["2026-12-24"], 8)
        XCTAssertEqual(hours["2026-12-26"], 10)
        XCTAssertEqual(hours["2026-12-27"], 10)
        XCTAssertEqual(hours["2026-12-28"], 13)
    }

    func testNoReminderOnDaysTheMealIsUsuallySkipped() throws {
        let days = try reminders { weekday, day in
            guard ![1, 7].contains(weekday) else { return [] }
            return [entry(1, "serving", at: try at(8, on: day), meal: .breakfast)]
        }.map(\.dayIdentifier)
        XCTAssertTrue(days.contains("2026-12-24"))
        XCTAssertFalse(days.contains("2026-12-26"))
        XCTAssertFalse(days.contains("2026-12-27"))
    }

    func testMealsAddedAnotherDayDoNotMoveTheTime() throws {
        var count = 0
        let targets = try reminders { _, day in
            count += 1
            let isLate = count.isMultiple(of: 2)
            let logged = try isLate ? XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: day)) : day
            return [entry(1, "serving", at: try at(isLate ? 22 : 12, on: logged))]
        }
        XCTAssertEqual(Set(hours(targets).values), [12])
    }

    func testNoReminderOnceALaterMealIsLoggedOrItIsTooLate() throws {
        let log: (Int, Date) throws -> [MealEntry] = { _, day in
            [self.entry(1, "serving", at: try self.at(8, on: day), meal: .breakfast)]
        }
        func today(_ targets: [SmartMealReminderService.ReminderTarget]) -> Int {
            targets.filter { $0.dayIdentifier == "2026-12-23" }.count
        }
        XCTAssertEqual(today(try reminders(at: 9, log: log)), 1)
        XCTAssertEqual(today(try reminders(at: 9, today: [entry(1, "serving", meal: .lunch)], log: log)), 0)
        XCTAssertEqual(today(try reminders(at: 18, log: log)), 0)
    }

    func testRepeatedFoodsAddTheirAmounts() {
        let pieces = ContentView.canopyTotalAmount(of: [entry(3, "pieces"), entry(3, "piece")])
        XCTAssertEqual(pieces?.amount, 6)
        XCTAssertEqual(pieces.map { CanopyUnit($0.unit).text($0.amount) }, "6 pieces")
        XCTAssertNil(ContentView.canopyTotalAmount(of: [entry(1, "cup"), entry(40, "g")]))
        XCTAssertNil(ContentView.canopyTotalAmount(of: [entry(1, "cup"), entry(nil, nil)]))
    }

    func testSpelledOutUnitsStepLikeTheirShortForms() {
        for (long, short) in [("milliliters", "ml"), ("kilograms", "kg"), ("mg", "g"), ("fluid ounces", "oz"), ("pounds", "lb"), ("liters", "l")] {
            XCTAssertEqual(CanopyUnit(long).mark, CanopyUnit(short).mark, long)
            XCTAssertEqual(CanopyUnit(long).nextAmount(after: 1), CanopyUnit(short).nextAmount(after: 1), long)
        }
    }

    func testOutOfRangeBodyDetailsHaveAProblem() {
        let good = BMRProfile(age: 30, sex: .male, heightFeet: 5, heightInches: 10, weightPounds: 170)
        XCTAssertNil(good.problem)
        var typo = good
        typo.weightPounds = 17
        XCTAssertNotNil(typo.problem)
    }
}
