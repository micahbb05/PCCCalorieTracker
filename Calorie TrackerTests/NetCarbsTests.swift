import XCTest
@testable import Calorie_Tracker

@MainActor
final class NetCarbsTests: XCTestCase {
    private let net = NutrientCatalog.definition(for: NetCarbs.key)

    private func entry(_ name: String, _ calories: Int, _ nutrients: [String: Int], recipe: Recipe? = nil) -> MealEntry {
        MealEntry(
            id: UUID(), name: name, calories: calories, nutrientValues: nutrients, servingAmount: 1, servingUnit: "bowl",
            loggedRecipe: recipe, createdAt: Date(), mealGroup: .lunch
        )
    }

    private func sources(_ entries: [MealEntry]) -> CanopyNutrientSources {
        CanopyNutrientSources(net, goal: 120, entries: entries) { $0.nutrientValues.nutrient(NetCarbs.key) ?? 0 }
    }

    func testCarbsMinusFiber() {
        XCTAssertEqual(["g_carbs": 24, "g_fiber": 10].nutrient(NetCarbs.key), 14)
        XCTAssertEqual(["g_carbs": 58].nutrient(NetCarbs.key), 58)
        XCTAssertEqual(["g_carbs": 2, "g_fiber": 3].nutrient(NetCarbs.key), 0, "Rounding can leave more fiber than carbs.")
        XCTAssertNil(["g_fiber": 3].nutrient(NetCarbs.key))
        XCTAssertNil([:].nutrient("g_carbs"))
    }

    func testTotalsMatchTheFoods() {
        let foods = [["g_carbs": 24, "g_fiber": 10], ["g_carbs": 2, "g_fiber": 3], ["g_protein": 30]]
        let totals = NetCarbs.totals(foods)
        XCTAssertEqual(totals, ["g_carbs": 26, "g_fiber": 13, "g_protein": 30, NetCarbs.key: 14])
        XCTAssertNil(NetCarbs.totals([["g_protein": 30]])[NetCarbs.key])
    }

    func testCanBeTrackedButNotTypedOrImported() {
        XCTAssertTrue(NutrientCatalog.knownKeys.contains(NetCarbs.key))
        XCTAssertFalse(net.isLimit)
        XCTAssertEqual(NetCarbs.typedKeys(for: ["g_protein", NetCarbs.key, "g_carbs"]), ["g_protein", "g_carbs", "g_fiber"])
        XCTAssertEqual(NetCarbs.typedKeys(for: ["g_protein", "g_fat"]), ["g_protein", "g_fat"])
        XCTAssertEqual(NutrientCatalog.acceptedImportedNutrientValues([NetCarbs.key: 9, "g_carbs": 12]), ["g_carbs": 12])
    }

    func testMissingFiberMakesTheTotalAMost() throws {
        let foods = [entry("Bowl", 620, ["g_carbs": 58]), entry("Oats", 150, ["g_carbs": 27, "g_fiber": 4]), entry("Salmon", 350, ["g_carbs": 0])]
        let result = sources(foods)
        XCTAssertEqual(result.total, 81)
        XCTAssertEqual(result.spokenTotal, "up to 81")
        XCTAssertEqual(result.sources.map(\.detail), ["58 carbs, fiber not listed", "27 carbs \u{2212} 4 fiber"])
        XCTAssertEqual(result.sources.map(\.isMost), [true, false])
        XCTAssertEqual(result.missing.map(\.name), ["Bowl"], "Without carbs there is no fiber to ask about.")
        XCTAssertEqual(result.missing.map(\.nutrient), ["g_fiber"])

        let estimated = sources([foods[0].adding(11, of: "g_fiber", isEstimate: true)] + foods.dropFirst())
        XCTAssertEqual(estimated.spokenTotal, "about 70")
        XCTAssertTrue(estimated.missing.isEmpty)
        XCTAssertEqual(sources([foods[0].adding(11, of: "g_fiber", isEstimate: false)]).spokenTotal, "47")
    }

    func testMissingCarbsCouldGoEitherWay() {
        let result = sources([entry("Soup", 200, [:]), entry("Bowl", 620, ["g_carbs": 58])])
        XCTAssertEqual(result.missing.map(\.nutrient).sorted(), ["g_carbs", "g_fiber"])
        XCTAssertEqual(result.spokenTotal, "58")
    }

    func testRecipeAsksAboutTheIngredientWithoutFiber() throws {
        let recipe = Recipe(name: "Bowl", ingredients: [
            RecipeIngredient(name: "Rice", baseCalories: 200, baseNutrients: ["g_carbs": 44], baseServingAmount: 1, servingUnit: "cup", logMultiplier: 0.5),
            RecipeIngredient(name: "Beans", baseCalories: 120, baseNutrients: ["g_carbs": 20, "g_fiber": 8], baseServingAmount: 1, servingUnit: "cup", logMultiplier: 1),
        ])
        let logged = entry("Bowl", 220, recipe.totalNutrients, recipe: recipe)
        XCTAssertEqual(sources([logged]).spokenTotal, "up to 34")
        let place = try XCTUnwrap(sources([logged]).missing.first?.places.first)
        let filled = logged.adding(1, of: "g_fiber", isEstimate: false, to: place.ingredient)
        XCTAssertEqual(sources([filled]).spokenTotal, "33")
    }

    // MARK: Labels whose carbs leave fiber out

    func testEuropeanFiberIsNotTakenOffTwice() {
        for (barcode, isOutside) in [("4000417025005", true), ("5000159407236", true), ("0038000138416", false), ("038000138416", false), ("7501055300846", false), ("40084077", false)] {
            XCTAssertEqual(NetCarbs.leavesFiberOut(barcode: barcode), isOutside, barcode)
        }
        let bread = ["g_carbs": 40, "g_fiber": 7].withFiberOutsideCarbs(true)
        XCTAssertEqual(bread.nutrient(NetCarbs.key), 40)
        XCTAssertEqual(bread["g_carbs"], 40, "Carbs stay as the package says.")
        XCTAssertTrue(NutrientCatalog.nonTrackableKeys.contains(NetCarbs.fiberOutsideCarbs))

        // With other food in a recipe, only the other food's fiber comes off.
        XCTAssertEqual(NetCarbs.totals([bread.merging(["g_carbs": 20, "g_fiber": 8], uniquingKeysWith: +)])[NetCarbs.key], 52)
        XCTAssertEqual(sources([entry("Bread", 220, bread)]).sources.map(\.detail), ["40 carbs"])
    }

    func testEuropeanFiberCanBeCorrectedAndFilledIn() {
        var bread = ["g_carbs": 40.0, "g_fiber": 7, NetCarbs.fiberOutsideCarbs: 7]
        bread.setNutrient("g_fiber", to: 9)
        XCTAssertEqual(bread.mapValues { Int($0) }.nutrient(NetCarbs.key), 40)

        let unlisted = entry("Bread", 220, ["g_carbs": 40].withFiberOutsideCarbs(true))
        XCTAssertEqual(sources([unlisted]).spokenTotal, "40")
        XCTAssertTrue(sources([unlisted]).missing.isEmpty)
        XCTAssertEqual(sources([unlisted.adding(5, of: "g_fiber", isEstimate: false)]).total, 40)
    }

    func testBarcodeProducts() throws {
        func product(_ code: String) throws -> OpenFoodFactsProduct {
            let json = #"{"code":"\#(code)","product_name":"Bread","serving_size":"50 g","serving_quantity":50,"nutriments":{"energy-kcal_100g":240,"carbohydrates_100g":40,"fiber_100g":8}}"#
            let decoded = try JSONDecoder().decode(OpenFoodFactsService.OFFProduct.self, from: Data(json.utf8))
            return try XCTUnwrap(OpenFoodFactsService.mapProduct(decoded, fallbackBarcode: code))
        }
        XCTAssertEqual(try product("4000417025005").nutrientValues.nutrient(NetCarbs.key), 20)
        XCTAssertEqual(try product("038000138416").nutrientValues.nutrient(NetCarbs.key), 16)
    }
}
