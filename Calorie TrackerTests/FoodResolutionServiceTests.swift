import XCTest
@testable import Calorie_Tracker

final class FoodResolutionServiceTests: XCTestCase {
    func testParsedRequestExtractsAmountUnitAndFoodAfterOf() {
        let parsed = FoodResolutionService.parsedRequest(
            from: FoodResolutionRequest(query: "15 grams of 2 percent cottage cheese")
        )

        XCTAssertEqual(parsed.amount, 15)
        XCTAssertEqual(parsed.unit, "grams")
        XCTAssertEqual(parsed.query, "2 percent cottage cheese")
    }

    func testPercentSpokenAsWordMatchesPercentSymbolQuickAddWithHighConfidence() async {
        let food = QuickAddFood(
            id: UUID(),
            name: "2% cottage cheese",
            calories: 84,
            nutrientValues: ["g_protein": 11],
            servingAmount: 100,
            servingUnit: "g",
            createdAt: Date(),
            lastUsedAt: Date()
        )

        let result = await FoodResolutionService().resolve(
            request: FoodResolutionRequest(query: "15 grams of 2 percent cottage cheese"),
            quickAddFoods: [food]
        )

        XCTAssertEqual(result?.candidate.food.name, "2% cottage cheese")
        XCTAssertEqual(result?.confidence, .high)
        XCTAssertEqual(result?.shouldAutoLog, true)
        XCTAssertEqual(result?.requestedAmount, 15)
        XCTAssertEqual(result?.requestedUnit, "grams")
        XCTAssertEqual(result?.multiplier ?? 0, 0.15, accuracy: 0.001)
    }
}
