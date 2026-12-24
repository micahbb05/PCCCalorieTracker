import XCTest
@testable import Calorie_Tracker

@MainActor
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

    private func product(_ json: String) throws -> OpenFoodFactsProduct {
        let decoded = try JSONDecoder().decode(OpenFoodFactsService.OFFProduct.self, from: Data(json.utf8))
        return try XCTUnwrap(OpenFoodFactsService.mapProduct(decoded, fallbackBarcode: "1"))
    }

    func testNoServingSizeMeansOneHundredGrams() throws {
        // Nutella lists only a unit.
        let nutella = try product(#"{"product_name":"Nutella","brands":"Ferrero, Nutella","serving_quantity_unit":"g","nutriments":{"energy-kcal_100g":539,"energy-kcal":539,"fat_100g":30.9}}"#)
        XCTAssertEqual(nutella.servingAmount, 100)
        XCTAssertEqual(nutella.servingUnit, "g")
        XCTAssertEqual(nutella.calories, 539)
        XCTAssertEqual(nutella.brand, "Ferrero")
    }

    func testServingWithoutItsOwnNumbersScalesFromOneHundredGrams() throws {
        let bar = try product(#"{"product_name":"Bar","serving_size":"1 bar (50 g)","nutriments":{"energy-kcal_100g":400,"proteins_100g":20}}"#)
        XCTAssertEqual(bar.servingAmount, 50)
        XCTAssertEqual(bar.calories, 200)
        XCTAssertEqual(bar.nutrientValues["g_protein"], 10)
        // "2 cookies" has no weight, so the numbers stay with the 100 g they describe.
        let cookies = try product(#"{"product_name":"Cookies","serving_size":"2 pieces","nutriments":{"energy-kcal_100g":480}}"#)
        XCTAssertEqual(cookies.servingAmount, 100)
        XCTAssertEqual(cookies.servingUnit, "g")
        XCTAssertEqual(cookies.calories, 480)
    }

    func testListedServingKeepsItsNumbersAndMineralsConvert() throws {
        let cereal = try product(#"{"product_name":"Cereal","serving_size":"1.5 cup (39 g)","serving_quantity":39,"serving_quantity_unit":"g","nutriments":{"energy-kcal_serving":140,"energy-kcal_100g":359,"iron_serving":0.0126,"potassium_100g":0.641,"vitamin-d_serving":0.000004}}"#)
        XCTAssertEqual(cereal.servingAmount, 39)
        XCTAssertEqual(cereal.calories, 140)
        XCTAssertEqual(cereal.nutrientValues["mg_iron"], 13)
        XCTAssertEqual(cereal.nutrientValues["mg_potassium"], 250)
        XCTAssertEqual(cereal.nutrientValues["mcg_vitamin_d"], 4)
    }
}
