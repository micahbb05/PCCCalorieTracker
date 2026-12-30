import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyFoodSuggestionTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// Monday.
    private var today: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 21))! }

    private func day(_ age: Int) -> Date { calendar.date(byAdding: .day, value: -age, to: today)! }

    private func food(_ name: String, _ hour: Double, _ meal: MealGroup, age: Int, calories: Int = 300) -> MealEntry {
        MealEntry(id: UUID(), name: name, calories: calories, nutrientValues: [:],
                  createdAt: day(age).addingTimeInterval(hour * 3600), mealGroup: meal)
    }

    private func rank(
        _ days: [Int: [MealEntry]], at hour: Double, meal: MealGroup = .lunch, shown: MealGroup? = nil,
        less: CanopyLessSuggested = CanopyLessSuggested()
    ) -> [String] {
        CanopyFoodSuggestions.rankedNames(
            now: today.addingTimeInterval(hour * 3600),
            calendar: calendar,
            currentMeal: meal,
            entriesByDay: Dictionary(uniqueKeysWithValues: days.map { (day($0.key), $0.value) }),
            less: less,
            kind: { ["ice cream", "brownie"].contains($0.name.lowercased()) ? .dessert : .meal }
        )[shown ?? meal] ?? []
    }

    /// Lunch at 12:15, ice cream saved as a snack half an hour later, and dinner.
    private var routine: [Int: [MealEntry]] {
        Dictionary(uniqueKeysWithValues: (1...14).map { age in
            (age, [
                food("Oatmeal", 8, .breakfast, age: age),
                food(age.isMultiple(of: 2) ? "Burrito" : "Sandwich", 12.25, .lunch, age: age, calories: 600),
                food("Ice cream", 12.75, .snack, age: age, calories: 200),
                food("Pasta", 19, .dinner, age: age, calories: 700),
            ])
        })
    }

    func testTimeOfDayDecidesWhatComesFirst() {
        XCTAssertEqual(rank(routine, at: 8, meal: .breakfast).first, "oatmeal")
        XCTAssertEqual(rank(routine, at: 19, meal: .dinner).first, "pasta")
        XCTAssertEqual(Set(rank(routine, at: 12.2).prefix(2)), ["burrito", "sandwich"])
    }

    func testDessertComesAfterLunchEvenWhenSavedAsSnack() {
        var days = routine
        days[0] = [food("Oatmeal", 8, .breakfast, age: 0), food("Burrito", 12.25, .lunch, age: 0, calories: 600)]
        let after = rank(days, at: 12.6)
        XCTAssertEqual(after.first, "ice cream")
        XCTAssertFalse(after.contains("burrito"), "Just eaten")
    }

    func testDessertFollowsLunchNeverHadBefore() {
        var days = routine
        days[0] = [food("Oatmeal", 8, .breakfast, age: 0), food("Ramen", 12.25, .lunch, age: 0, calories: 620)]
        XCTAssertEqual(rank(days, at: 12.6).first, "ice cream")
    }

    func testOnlyHabitualRepeatsComeBackTheSameDay() {
        var days = Dictionary(uniqueKeysWithValues: (1...10).map { age in
            (age, [food("Gummies", 10, .snack, age: age), food("Gummies", 16, .snack, age: age), food("Toast", 9, .breakfast, age: age)])
        })
        days[0] = [food("Toast", 9, .breakfast, age: 0), food("Gummies", 10, .snack, age: 0)]
        XCTAssertEqual(rank(days, at: 16, meal: .snack), ["gummies"])
    }

    func testSkipsOneOffsAndPhotoPlaceholders() {
        var days: [Int: [MealEntry]] = [2: [food("Once", 12, .lunch, age: 2), food("Once", 12.1, .lunch, age: 2)]]
        for age in 1...5 { days[age, default: []] += [food("Dinner", 12, .lunch, age: age), food("Manual entry", 12, .lunch, age: age)] }
        XCTAssertEqual(rank(days, at: 12), [])
    }

    func testOtherMealsOfferOnlyTheirOwnFoods() {
        XCTAssertEqual(rank(routine, at: 12.2, shown: .breakfast), ["oatmeal"])
    }

    func testSuggestLessHidesUntilEatenOftenAgain() {
        var less = CanopyLessSuggested()
        less.add("Burrito", at: .lunch, date: day(5).addingTimeInterval(13 * 3600))
        func burritos(_ ages: [Int]) -> [Int: [MealEntry]] {
            Dictionary(uniqueKeysWithValues: ages.map { ($0, [food("Burrito", 12, .lunch, age: $0)]) })
        }
        XCTAssertEqual(rank(burritos([2, 3, 4, 5, 6, 7]), at: 12, less: less), [])
        XCTAssertEqual(rank(burritos([1, 2, 3, 4, 5, 6]), at: 12, less: less), ["burrito"])
        less.remove("burrito", at: .lunch)
        XCTAssertEqual(rank(burritos([5, 6]), at: 12, less: less), ["burrito"])
    }

    func testSuggestLessIsRemembered() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "CanopyLessSuggestedTests"))
        defer { defaults.removePersistentDomain(forName: "CanopyLessSuggestedTests") }
        var less = CanopyLessSuggested()
        less.add("Tea", at: .lunch)
        less.add("tea", at: .lunch)
        less.save(to: defaults)
        XCTAssertEqual(CanopyLessSuggested.load(from: defaults).request(for: "TEA", at: .lunch)?.times, 2)
    }

    func testStockNamesAreOnlyTheOnesNobodyTypes() {
        for name in ["Nutrition Facts Scan", " listed macros ", "Manual Entry"] { XCTAssertTrue(CanopyFoodSuggestions.isStockName(name), name) }
        for name in ["Lunch", "Cheerios Nutrition Facts", "Snack", ""] { XCTAssertFalse(CanopyFoodSuggestions.isStockName(name), name) }
    }
}
