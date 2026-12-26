import XCTest
@testable import Calorie_Tracker

/// The model names foods and amounts; these are the numbers put to them.
@MainActor
final class OnDeviceFoodEstimatorTests: XCTestCase {
    private typealias Guess = OnDeviceFoodEstimator.Guess

    func testCaloriesComeFromTheFoodListAndNotTheModel() async throws {
        let guess = Guess(name: "white rice", amount: 1, unit: "cup", grams: 158, calories: 900)
        let food = await OnDeviceFoodEstimator.numbers(for: guess)
        XCTAssertEqual(food.name, "White rice")
        XCTAssertTrue((170...240).contains(food.calories), "\(food.calories)")
        XCTAssertGreaterThan(food.nutrients["g_carbs"] ?? 0, 30)
    }

    func testWrittenWeightBeatsTheModelsGuessAtIt() async throws {
        let small = await OnDeviceFoodEstimator.numbers(for: Guess(name: "chicken breast", amount: 4, unit: "oz", grams: 999))
        let large = await OnDeviceFoodEstimator.numbers(for: Guess(name: "chicken breast", amount: 8, unit: "oz", grams: 1))
        XCTAssertTrue((120...230).contains(small.calories), "\(small.calories)")
        XCTAssertEqual(Double(large.calories), Double(small.calories) * 2, accuracy: 2)
    }

    func testPlainWordsNeedNoModel() async throws {
        let foods = await OnDeviceFoodEstimator.written("2 scrambled eggs and half a banana with 200g greek yogurt")
        let items = try XCTUnwrap(foods)
        XCTAssertEqual(items.map(\.name), ["Scrambled eggs", "Banana", "Greek yogurt"])
        XCTAssertTrue((130...170).contains(items[0].calories), "\(items[0].calories)")
        XCTAssertTrue((45...60).contains(items[1].calories), "\(items[1].calories)")
        XCTAssertEqual(items[2].amount, 200)
        XCTAssertEqual(items[2].unit, "g")
        let unclear = await OnDeviceFoodEstimator.written("whatever was left from lunch")
        XCTAssertNil(unclear)
    }

    func testUnlistedFoodKeepsTheModelsNumbers() async throws {
        let guess = Guess(name: "zorblax surprise", amount: 1, unit: "bowl", grams: 300, calories: 410, protein: 20, carbs: 40, fat: 18)
        let food = await OnDeviceFoodEstimator.numbers(for: guess)
        XCTAssertEqual(food.calories, 410)
        XCTAssertEqual(food.nutrients, ["g_protein": 20, "g_carbs": 40, "g_fat": 18])
    }

    func testCorrectionKeepsNumbersThatWereRight() async throws {
        let before = AIJobDraft.Item(name: "Greek yogurt", amount: 1, unit: "cup", calories: 120, nutrients: ["g_protein": 15])
        let same = await OnDeviceFoodEstimator.numbers(for: Guess(name: "greek yogurt", amount: 1, unit: "cup", calories: 300), keeping: [before])
        XCTAssertEqual(same, before)
        let half = await OnDeviceFoodEstimator.numbers(for: Guess(name: "greek yogurt", amount: 0.5, unit: "cup"), keeping: [before])
        XCTAssertEqual(half.calories, 60)
    }

    func testOnlyFoodsWithEveryWordCount() async throws {
        let unknown = await OnDeviceFoodEstimator.listed("zorblax rice")
        XCTAssertNil(unknown)
        let toast = await OnDeviceFoodEstimator.listed("toast")
        XCTAssertNotEqual(toast?.name, "Avocado toast")
        let cooked = await OnDeviceFoodEstimator.listed("grilled chicken breast")
        XCTAssertFalse(try XCTUnwrap(cooked).words.contains("raw"))
    }
}
