import XCTest
@testable import Calorie_Tracker

/// Uses the foods that come with the app.
@MainActor
final class CommonFoodsTests: XCTestCase {
    private func results(_ text: String) async -> CommonFoods.Results { await CommonFoods.results(for: text) }

    private func top(_ text: String) async -> CommonFoods.Entry? { await results(text).foods.first }

    func testEveryFoodAndPickIsRead() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "CommonFoods", withExtension: "tsv"))
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        let foods = lines.filter { !"#!@".contains($0.first!) }
        XCTAssertGreaterThan(foods.count, 12_000)
        let ids = Set(foods.map { $0.split(separator: "\t")[0] })
        XCTAssertEqual(ids.count, foods.count)
        for line in lines where line.first == "@" {
            let parts = line.dropFirst().split(separator: "\t")
            let wanted = parts[1].split(separator: " ")
            XCTAssertTrue(wanted.allSatisfy(ids.contains), String(line))
            // The app and the script that makes the file must split words the same way.
            let found = await results(String(parts[0])).foods.first?.id
            XCTAssertEqual(found, String(wanted[0]), String(parts[0]))
        }
    }

    func testCommonWordsFindPlainFoodsWithoutRestaurants() async {
        for (text, name) in [
            ("chicken", "Chicken breast, boneless skinless, cooked"), ("chick", "Chicken breast, boneless skinless, cooked"),
            ("boneless skinless chicken thighs", "Chicken thigh, skinless, cooked"), ("bananna", "Banana"), ("white rice", "White rice, cooked"),
            ("80/20 ground beef", "80% lean ground beef, cooked"), ("chili", "Chili con carne"), ("gala apple", "Gala apples"),
        ] {
            let found = await results(text)
            XCTAssertEqual(found.foods.first?.name, name, text)
            XCTAssertTrue(found.restaurantFoods.isEmpty, text)
            XCTAssertLessThanOrEqual(found.foods.count, 20, text)
        }
    }

    func testRestaurantsShowOnlyWhenMeant() async throws {
        let mac = await results("big mac")
        XCTAssertEqual(mac.restaurantFoods.map { $0.entries[0].name }, ["Big Mac"])
        XCTAssertEqual(mac.restaurantFoods[0].entries[0].calories, 580)
        XCTAssertTrue(mac.foods.isEmpty)

        let chipotle = await results("chipotle")
        XCTAssertEqual(chipotle.restaurant, "Chipotle")
        XCTAssertTrue(chipotle.isMenu)
        XCTAssertGreaterThan(chipotle.restaurantFoods.count, 40)

        let missing = await results("mcdonalds sushi")
        XCTAssertTrue(missing.isMenu)
    }

    func testSizesShareOneRow() async throws {
        let small = await results("mcdonalds fries").restaurantFoods
        XCTAssertEqual(small.count, 1)
        XCTAssertEqual(small[0].entries.map(\.size), ["Small", "Medium", "Large"])
        XCTAssertEqual(small[0].entries[small[0].usual].size, "Medium")
        let large = await results("large fries mcdonalds").restaurantFoods
        XCTAssertEqual(large[0].entries[large[0].usual].size, "Large")

        let item = CanopyMenuItem(small[0], isInMenu: false)
        XCTAssertEqual(item.usual.name, "McDonald's World Famous Fries, medium")
        XCTAssertEqual(item.title(for: nil), "World Famous Fries")
        XCTAssertEqual(item.title(for: item.usual), "World Famous Fries, medium")
    }

    func testOnlineSearchIsOnlyForWhatIsMissing() async {
        for text in ["chicken thigh", "halibut", "whopper", "pad thai", "frappuccino"] {
            let search = CanopyCommonSearch()
            await search.search(text)
            XCTAssertEqual(search.state, .loaded, text)
            XCTAssertTrue(search.needsCredit, text)
        }
        let unknown = await results("xyzzy")
        XCTAssertTrue(unknown.isEmpty)
    }

    func testTypedAmounts() async throws {
        let banana = CanopyFood(try await unwrapped("banana"))
        let weighed = try XCTUnwrap(CanopyTypedAmount("236 g banana")?.applied(to: banana))
        XCTAssertEqual(weighed.servingUnit, "g")
        XCTAssertEqual(CanopyPortion(weighed).calories, 210)

        let rice = CanopyFood(try await unwrapped("white rice"))
        XCTAssertEqual(CanopyTypedAmount("2 cups white rice")?.applied(to: rice)?.usualAmount, 2)
        let ounces = try XCTUnwrap(CanopyTypedAmount("4 oz white rice")?.applied(to: rice))
        XCTAssertEqual(Double(CanopyPortion(ounces).calories), 147, accuracy: 2)

        let found = await results("big mac").restaurantFoods
        let mac = CanopyFood(try XCTUnwrap(found.first).entries[0])
        XCTAssertEqual(mac.name, "McDonald's Big Mac")
        XCTAssertEqual(CanopyTypedAmount("2 big macs")?.applied(to: mac)?.usualAmount, 2)

        XCTAssertNil(CanopyTypedAmount("80/20 ground beef"))
        XCTAssertEqual(CanopyTypedAmount("1/2 cup rice")?.amount, 0.5)
    }

    func testFoodsMeasuredInCupsAreWeighed() async throws {
        let broccoli = CanopyFood(try await unwrapped("broccoli"))
        XCTAssertEqual(broccoli.servingUnit, "cup")
        let weighed = broccoli.weighed()
        XCTAssertEqual(weighed.servingUnit, "g")
        XCTAssertEqual(weighed.usualAmount, 91)
        XCTAssertEqual(CanopyPortion(weighed).calories, CanopyPortion(broccoli).calories)

        let rice = CanopyFood(try await unwrapped("white rice"))
        let typed = try XCTUnwrap(CanopyTypedAmount("2 cups white rice")?.applied(to: rice.weighed()))
        XCTAssertEqual(typed.servingUnit, "cup")
        XCTAssertEqual(typed.usualAmount, 2)
        XCTAssertEqual(Double(CanopyPortion(typed).calories), Double(CanopyPortion(rice).calories) * 2, accuracy: 2)
        // Counted foods and drinks stay as they are.
        for text in ["banana", "whole milk"] {
            let food = CanopyFood(try await unwrapped(text))
            XCTAssertEqual(food.weighed().servingUnit, food.servingUnit, text)
        }
    }

    func testSearchFollowsThePortionSetting() async {
        let key = "aiPortionMeasurementPreferenceRaw", before = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        for (setting, unit) in [("preferWeight", "g"), ("preferHousehold", "cup")] {
            UserDefaults.standard.set(setting, forKey: key)
            let search = CanopyCommonSearch()
            await search.search("broccoli")
            XCTAssertEqual(search.foods.first?.servingUnit, unit, setting)
        }
    }

    func testRawAndCookedMeatUseSeparateUSDAProfiles() async throws {
        let raw = try await unwrapped("93/7 ground turkey raw")
        let cooked = try await unwrapped("93/7 ground turkey cooked")
        XCTAssertEqual(raw.metricAmount, 113.4)
        XCTAssertEqual(cooked.metricAmount, raw.metricAmount)
        XCTAssertEqual(raw.calories, 170.1)
        XCTAssertEqual(cooked.calories, 241.54)
        XCTAssertEqual(raw.nutrients["g_protein"], 21.24)
        XCTAssertEqual(cooked.nutrients["g_protein"], 30.73)
        XCTAssertEqual(cooked.nutrients["g_fat"], 13.15)
        let grilled = try await unwrapped("grilled chicken breast")
        XCTAssertEqual(grilled.id, "usda-171534")
    }

    func testRestaurantNutritionIsPerOrder() async throws {
        let nuggets = await results("arbys steak nuggets")
        let sizes = try XCTUnwrap(nuggets.restaurantFoods.first).entries
        XCTAssertEqual(sizes.map(\.amount), [5, 9])
        XCTAssertEqual(sizes.map(\.calories), [140, 240])
        XCTAssertEqual(sizes.map { $0.nutrients["g_protein"] }, [20, 36])
        let fruit = await results("chick fil a fruit cup")
        let cup = try XCTUnwrap(fruit.restaurantFoods.first?.entries.first { $0.size == "Medium" })
        XCTAssertEqual(cup.metricAmount, 125)
        XCTAssertEqual(cup.nutrients["g_carbs"], 16)
        XCTAssertNil(cup.nutrients["g_added_sugar"])
    }

    func testOnlyListedNutrientsAreGiven() async throws {
        let mac = await results("big mac").restaurantFoods[0].entries[0]
        XCTAssertNotNil(mac.nutrients["mg_sodium"])
        XCTAssertNil(mac.nutrients["mg_iron"])
        let banana = try await unwrapped("banana")
        XCTAssertGreaterThan(banana.nutrients["mg_potassium"] ?? 0, 300)
    }

    private func unwrapped(_ text: String) async throws -> CommonFoods.Entry {
        let found = await top(text)
        return try XCTUnwrap(found)
    }
}
