import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyDayChangesTests: XCTestCase {
    private struct Item: Identifiable, Equatable { let id: Int }

    private func removed(_ ids: Set<Int>, from items: [Item]) -> [(offset: Int, element: Item)] {
        items.enumerated().filter { ids.contains($0.element.id) }
    }

    // MARK: Undo

    func testUndoReturnsItemsToTheirPlaces() {
        let all = (1...5).map(Item.init)
        var left = all.filter { ![1, 3, 5].contains($0.id) }
        left.putBack(removed([1, 3, 5], from: all))
        XCTAssertEqual(left, all)
    }

    func testUndoSkipsWhatIsAlreadyBackAndFitsAShorterList() {
        let all = (1...4).map(Item.init)
        var list = [Item(id: 4)]
        list.putBack(removed([3, 4], from: all))
        XCTAssertEqual(list, [Item(id: 4), Item(id: 3)])
    }

    // MARK: Calorie balance

    private func balance(_ consumed: Int, isCutting: Bool = true, starting: Int = 0) -> CalorieBalanceState {
        var state = CalorieBalanceState.default
        state.isEnabled = true
        state.remainingBalanceCalories = starting
        state.applyCompletedDay("2026-12-22", consumed: consumed, goal: 1_800, burned: 2_000, isCutting: isCutting)
        return state
    }

    func testChangingYesterdayMatchesLoggingItThen() {
        for isCutting in [true, false] {
            for (before, after) in [(2_300, 2_600), (2_600, 1_900), (1_500, 2_100), (2_100, 1_500)] {
                var state = balance(before, isCutting: isCutting, starting: 400)
                state.recountLastDay("2026-12-22", consumed: after, goal: 1_800, burned: 2_000, isCutting: isCutting)
                XCTAssertEqual(state, balance(after, isCutting: isCutting, starting: 400), "\(before) to \(after)")
            }
        }
    }

    func testOlderDaysLeaveTheBalanceAlone() {
        let state = balance(2_300)
        var changed = state
        changed.recountLastDay("2026-12-21", consumed: 5_000, goal: 1_800, burned: 2_000, isCutting: true)
        XCTAssertEqual(changed, state)
    }

    // MARK: Progress

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    private func points(_ calories: [Int], from start: DateComponents) -> [ContentView.CalorieGraphPoint] {
        let first = calendar.date(from: start)!
        return calories.enumerated().map { index, calories in
            ContentView.CalorieGraphPoint(
                dayIdentifier: "\(index)", date: calendar.date(byAdding: .day, value: index, to: first)!,
                calories: calories, goal: 2_000, burned: 2_500
            )
        }
    }

    private func bars(_ points: [ContentView.CalorieGraphPoint], _ span: CanopyProgressBar.Span) -> [CanopyProgressBar] {
        CanopyProgressBar.bars(points, by: span, calendar: calendar) { _ in .deficit }
    }

    func testDaysKeepTheirOwnGoalColor() {
        let start = DateComponents(year: 2026, month: 12, day: 1)
        XCTAssertEqual(bars(points([2_000, 2_400, 2_600, 0], from: start), .day).map(\.level), [.inGoal, .overGoal, .overBurned, .inGoal])
    }

    func testWeeksEndOnTheLatestDayAndSkipMissedDays() {
        let calories = [900, 900, 900] + [2_100, 0, 0, 0, 0, 0, 1_900]
        let weeks = bars(points(calories, from: DateComponents(year: 2026, month: 12, day: 1)), .week)
        XCTAssertEqual(weeks.map(\.calories), [900, 2_000])
    }

    func testMonthsFollowTheCalendar() {
        let months = bars(points(Array(repeating: 2_000, count: 45), from: DateComponents(year: 2026, month: 11, day: 20)), .month)
        XCTAssertEqual(months.map { calendar.component(.month, from: $0.date) }, [11, 12, 1])
    }

    // MARK: Weight

    func testRecentWeighInsKeepOlderHistory() {
        func day(_ id: String, _ pounds: Double) -> HealthWeighInDay {
            HealthWeighInDay(
                dayIdentifier: id, representativePounds: pounds, selectedSampleDate: Date(timeIntervalSince1970: 0),
                selectionMethod: .morningEarliest, sampleCount: 1, samples: []
            )
        }
        let saved = [day("2025-01-01", 200), day("2026-12-01", 181), day("2026-12-02", 180)]
        let recent = [day("2026-12-01", 182), day("2026-12-03", 179)]
        XCTAssertEqual(ContentView.mergedWeighIns(saved: saved, recent: recent), [saved[0]] + recent)
        XCTAssertEqual(ContentView.mergedWeighIns(saved: saved, recent: []), saved)
    }
}
