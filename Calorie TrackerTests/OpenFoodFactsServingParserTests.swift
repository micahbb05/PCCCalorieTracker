import XCTest
@testable import Calorie_Tracker

final class OpenFoodFactsServingParserTests: XCTestCase {
    func testUsesServingSizeUnitWhenStructuredUnitIsMissing() {
        let amount = OpenFoodFactsServingParser.normalizedServingAmount(
            quantity: 57,
            servingSize: "57 g"
        )
        let unit = OpenFoodFactsServingParser.normalizedServingUnit(
            quantityUnit: nil,
            servingSize: "57 g",
            amount: amount
        )

        XCTAssertEqual(amount, 57)
        XCTAssertEqual(unit, "g")
    }

    func testPrefersExplicitMeasurementInsideServingSizeDescription() {
        let amount = OpenFoodFactsServingParser.normalizedServingAmount(
            quantity: nil,
            servingSize: "1 bar (57 g)"
        )
        let unit = OpenFoodFactsServingParser.normalizedServingUnit(
            quantityUnit: nil,
            servingSize: "1 bar (57 g)",
            amount: amount
        )

        XCTAssertEqual(amount, 57)
        XCTAssertEqual(unit, "g")
    }
}
