import XCTest
@testable import Calorie_Tracker

/// Ingredient swaps, the weight trend and the week in review.
@MainActor
final class CanopyInsightTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    /// A Monday.
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 3, day: 2))! }

    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }

    private func food(_ name: String, _ calories: Int, protein: Int, _ amount: Double = 1, _ unit: String = "serving") -> CanopyFood {
        CanopyFood(name: name, calories: calories, nutrients: ["g_protein": protein], servingAmount: amount, servingUnit: unit, origin: .logged(nil))
    }

    // MARK: Swaps

    private func ingredient(_ name: String, id: UUID = UUID(), _ calories: Int, p: Int, c: Int, f: Int, _ amount: Double = 4) -> RecipeIngredient {
        RecipeIngredient(id: id, name: name, baseCalories: calories, baseNutrients: ["g_protein": p, "g_carbs": c, "g_fat": f], baseServingAmount: amount, servingUnit: "oz")
    }

    func testPastSwapsComeFirstInTheAmountUsed() {
        let beef = ingredient("Ground Beef", 280, p: 26, c: 0, f: 20), rice = ingredient("Rice", 150, p: 3, c: 33, f: 0)
        let saved = Recipe(name: "Bowl", ingredients: [beef, rice])
        func version(_ name: String) -> Recipe {
            var copy = saved
            copy.ingredients[0] = ingredient(name, id: beef.id, 180, p: 26, c: 0, f: 8)
            // Half of it was eaten.
            return copy.scaled(by: 0.5)
        }
        let swaps = CanopySwaps(for: beef, in: saved, versions: [version("Tofu"), version("Turkey"), version("Turkey"), saved], foods: [])
        XCTAssertEqual(swaps.used.map(\.name), ["Turkey", "Tofu"])
        XCTAssertEqual(swaps.used[0].usualAmount, 4, accuracy: 0.01)
        XCTAssertFalse(swaps.suggested.contains { ["Turkey", "Tofu", "Rice", "Ground Beef"].contains($0.name) })
    }

    func testSwapsFromOtherRecipesThenFoodsLikeIt() {
        let id = UUID()
        let beef = ingredient("Ground Beef", 280, p: 26, c: 0, f: 20)
        let chili = Recipe(name: "Chili", ingredients: [ingredient("Ground Beef", id: id, 280, p: 26, c: 0, f: 20)])
        var turkeyChili = chili
        turkeyChili.ingredients[0] = ingredient("Turkey", id: id, 180, p: 26, c: 0, f: 8)
        func library(_ name: String, _ calories: Int, p: Int, c: Int, f: Int) -> CanopyFood {
            CanopyFood(name: name, calories: calories, nutrients: ["g_protein": p, "g_carbs": c, "g_fat": f], servingAmount: 4, servingUnit: "oz", origin: .logged(nil))
        }
        let foods = [library("Apple", 95, p: 0, c: 25, f: 0), library("Beef Strips", 260, p: 28, c: 0, f: 16)]
        let bowl = Recipe(name: "Bowl", ingredients: [beef])
        let swaps = CanopySwaps(for: beef, in: bowl, versions: [turkeyChili, chili, bowl], foods: foods)
        XCTAssertTrue(swaps.used.isEmpty)
        XCTAssertEqual(swaps.suggested.map(\.name), ["Turkey", "Beef Strips"])
    }

    // MARK: Weight

    private func weighIn(_ offset: Int, _ pounds: Double) -> HealthWeighInDay {
        HealthWeighInDay(
            dayIdentifier: "day\(offset)", representativePounds: pounds, selectedSampleDate: day(offset),
            selectionMethod: .morningEarliest, sampleCount: 1, samples: []
        )
    }

    func testWeightIsSmoothedAndComparedAcrossTheRange() throws {
        let trend = CanopyWeightTrend(weighIns: (0...60).map { weighIn($0, 180 - Double($0) * 0.1 + ($0.isMultiple(of: 2) ? 1 : -1)) }, start: day(30), end: day(60))
        XCTAssertEqual(trend.points.count, 31)
        XCTAssertNil(trend.changeStart)
        XCTAssertEqual(try XCTUnwrap(trend.change), -3, accuracy: 0.3)
        XCTAssertEqual(try XCTUnwrap(trend.pace), -0.7, accuracy: 0.1)
        // A swing of two pounds on the scale barely moves it.
        for (a, b) in zip(trend.points, trend.points.dropFirst()) { XCTAssertLessThan(abs(a.pounds - b.pounds), 0.5) }
    }

    func testWeightChangeSaysWhenItCannotReachBackToTheStart() {
        let trend = CanopyWeightTrend(weighIns: [weighIn(20, 180), weighIn(25, 179)], start: day(0), end: day(26))
        XCTAssertEqual(trend.changeStart, day(20))
        XCTAssertTrue(trend.changeText(.thirtyDays)?.contains("since") == true)
        XCTAssertNil(trend.pace)
        XCTAssertNil(CanopyWeightTrend(weighIns: [weighIn(1, 180)], start: day(0), end: day(2)).change)
        XCTAssertNil(CanopyWeightTrend(weighIns: [], start: day(0), end: day(2)).latest)
    }

    func testExpectedStartsWhereWeighInsDo() {
        let expected = (0..<10).map { ContentView.WeightChangePoint(date: day($0), change: -Double($0 + 1) * 0.1, series: .expected) }
        let trend = CanopyWeightTrend(weighIns: [weighIn(4, 180), weighIn(9, 179)], start: day(0), end: day(10), expected: expected)
        XCTAssertEqual(trend.expected.first?.pounds, 180)
        // Six more days of food, at a tenth of a pound each.
        XCTAssertEqual(trend.expected.last?.pounds ?? 0, 179.4, accuracy: 0.001)
    }

    func testExpectedWaitsForTheFirstLoggedFood() {
        let expected = (0..<10).map { ContentView.WeightChangePoint(date: day($0), change: $0 < 6 ? 0 : -Double($0 - 5) * 0.1, series: .expected) }
        let trend = CanopyWeightTrend(weighIns: [weighIn(0, 180), weighIn(9, 180)], start: day(0), end: day(10), expected: expected)
        XCTAssertEqual(trend.expected.first?.date, day(6))
        XCTAssertEqual(trend.expected.last?.pounds ?? 0, 179.6, accuracy: 0.001)
        let none = CanopyWeightTrend(weighIns: [weighIn(0, 180), weighIn(9, 180)], start: day(0), end: day(10), expected: Array(expected.prefix(6)))
        XCTAssertTrue(none.expected.isEmpty)
    }

    func testLearnedWeightsReplaceSmoothing() throws {
        let weights = Dictionary(uniqueKeysWithValues: (0..<10).map { ("day\($0)", 180 - Double($0) * 0.2) })
        let trend = CanopyWeightTrend(
            weighIns: [weighIn(0, 182), weighIn(9, 176)], start: day(0), end: day(10),
            learned: CanopyLearnedWeights(weights: weights, changes: [:])
        )
        XCTAssertEqual(trend.points.map(\.scale), [182, 176])
        XCTAssertEqual(try XCTUnwrap(trend.change), -1.8, accuracy: 0.001)
    }

    // MARK: Week in review

    private func week(_ eaten: [Int], goalType: ContentView.GoalType = .deficit, protein: Int = 150) -> CanopyWeek {
        let days = eaten.enumerated().map { index, calories in
            ContentView.CalorieGraphPoint(dayIdentifier: "day\(index)", date: day(index), calories: calories, goal: 2000, burned: 2500)
        }
        return CanopyWeek(
            days: days, goalType: goalType, proteinByDay: Dictionary(uniqueKeysWithValues: days.map { ($0.dayIdentifier, protein) }),
            proteinGoal: 150, calendar: calendar
        )
    }

    func testWeekendNoteOnlyWhenItIsTrue() {
        let undone = week([1900, 1900, 1900, 1900, 1900, 2600, 2300])
        XCTAssertEqual(undone.reached, 5)
        XCTAssertEqual(undone.notes.map(\.title), ["The weekend undid the weekdays"])
        XCTAssertEqual(undone.notes.first?.detail, "You were 500 under on weekdays and 900 over on the weekend.")
        XCTAssertEqual(week([1700, 1700, 1700, 1700, 1700, 2300, 2000]).notes.map(\.title), ["The weekend went over your goal"])
        XCTAssertTrue(week([2100, 2100, 2100, 2100, 2100, 2600, 2300]).notes.isEmpty)
        XCTAssertTrue(week([1900, 1900, 1900, 1900, 1900, 2600, 2300], goalType: .surplus).notes.isEmpty)
    }

    func testUnloggedDaysAreLeftOut() {
        let week = week([1900, 0, 1900, 2100, 0, 1900, 1900], protein: 138)
        XCTAssertEqual(week.loggedCount, 5)
        XCTAssertEqual(week.reached, 4)
        XCTAssertEqual(week.net, -560)
        XCTAssertEqual(week.reachedText, "logged days at or under your goal")
        XCTAssertEqual(week.notes.map(\.title), ["Protein was 12 g short a day"])
        let empty = self.week([0, 0, 0, 0, 0, 0, 0])
        XCTAssertNil(empty.net)
        XCTAssertTrue(empty.notes.isEmpty)
    }

    func testProteinFoodsAreRankedByProteinForTheirCalories() {
        let foods = [food("Pizza", 600, protein: 25), food("Chicken", 280, protein: 53), food("Yogurt", 150, protein: 20), food("Cracker", 20, protein: 2)]
        XCTAssertEqual(CanopyWeek.proteinFoods(foods).map(\.food.name), ["Chicken", "Yogurt"])
    }
}
