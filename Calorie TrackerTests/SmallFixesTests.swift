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
            createdAt: date, mealGroup: meal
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
            XCTAssertEqual(calendar.dateComponents([.hour, .minute], from: target.fireDate), DateComponents(hour: 12, minute: 45))
        }
    }

    func testNoSecondReminderTheSameDay() throws {
        XCTAssertEqual(try reminders(at: 14, delivered: [.lunch]).first?.dayIdentifier, "2026-12-24")
        XCTAssertEqual(try reminders(at: 9, loggedToday: true).first?.dayIdentifier, "2026-12-24")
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
