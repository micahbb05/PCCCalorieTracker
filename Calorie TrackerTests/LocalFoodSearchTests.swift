import XCTest
@testable import Calorie_Tracker

@MainActor
final class LocalFoodSearchTests: XCTestCase {
    private func search(_ query: String, library: [CanopyFood] = [], served: [CanopyFood] = []) async -> LocalFoodSearch {
        let common = CanopyCommonSearch()
        await common.search(CanopyCommonSearch.words(in: query))
        return LocalFoodSearch(query: query, library: library, served: served, common: common)
    }

    func testRelatedFoodsWaitBehindShowMore() async {
        for (query, related) in [("banana", "Banana bread"), ("apple", "Apple juice"), ("peanut butter", "Peanut butter and jelly sandwich")] {
            let result = await search(query)
            XCTAssertFalse(result.needsAI, query)
            XCTAssertNotNil(result.best)
            XCTAssertTrue(result.plain.items.dropFirst(result.plain.limit).contains { $0.name == related }, query)
            XCTAssertFalse(result.plain.items.contains { $0.id == result.best?.id })
        }
    }

    func testLocalAnswers() async {
        for query in ["bananna", "chicken breast", "frijoles negros", "Big Mac", "2% milk", "80/20 ground beef"] {
            let result = await search(query)
            XCTAssertNotNil(result.best, query)
            XCTAssertFalse(result.needsAI, query)
        }
        for query in ["2 bananas", "2 large eggs", "6 oz grilled chicken", "200g white rice"] {
            let result = await search(query)
            XCTAssertEqual(result.best?.hasTypedAmount, true, query)
            XCTAssertFalse(result.needsAI, query)
        }
        for query in ["Chipotle", "350", "latte 190 cal"] {
            let result = await search(query)
            XCTAssertFalse(result.needsAI, query)
            XCTAssertNil(result.best, query)
        }
        let fries = await search("large fries mcdonalds")
        XCTAssertEqual(fries.bestMenu?.sizes.count, 3)
        XCTAssertEqual(fries.best?.name, "McDonald's World Famous Fries, large")
    }

    func testPartialMatchesAndUnsupportedPortionsStillAskAI() async {
        for query in ["xyzzy", "mcdonalds sushi", "2 plates of banana", "chicken breast stuffed with spinach and cheese",
                      "2 eggs and 3 slices of toast", "banana and peanut butter smoothie with collagen"] {
            let result = await search(query)
            XCTAssertTrue(result.needsAI, query)
            XCTAssertNil(result.best, query)
        }
    }

    func testHistoryAndDining() async {
        var banana = CanopyFood(id: "mine", name: "Banana", calories: 105, nutrients: [:], servingAmount: 1, servingUnit: "banana", origin: .packaged)
        banana.wasEaten = true
        let bread = CanopyFood(name: "Banana bread", calories: 250, nutrients: [:], servingAmount: 1, servingUnit: "slice", origin: .packaged)
        let result = await search("banana", library: [bread, banana], served: [banana])
        XCTAssertEqual(result.best?.id, "mine")
        // Your own foods stay in view beside a better common match.
        XCTAssertEqual(result.saved.items.map(\.name), ["Banana bread"])
        XCTAssertEqual(result.saved.limit, 1)
        XCTAssertEqual(result.saved.disclosureCount, 0)
        XCTAssertTrue(result.served.items.isEmpty)
        XCTAssertFalse(result.plain.items.contains { $0.name == "Banana" })
        let dining = await search("banana", served: [banana])
        XCTAssertEqual(dining.best?.id, "mine")
    }

    func testUnmeasuredRecentFoodsComeLast() async {
        func logged(_ name: String, _ amount: Double, _ unit: String) -> CanopyFood {
            var food = CanopyFood(id: "\(name) \(unit)", name: name, calories: 400, nutrients: [:], servingAmount: amount, servingUnit: unit, origin: .logged(nil))
            food.wasEaten = true
            food.logCount = 50
            return food
        }
        let serving = logged("Fried rice", 1, "Servings"), measured = logged("Fried rice with egg", 200, "g")
        let result = await search("fried rice", library: [serving, measured])
        XCTAssertNotNil(result.best)
        XCTAssertNotEqual(result.best?.id, serving.id)
        // Its calories are your own, so a common food of the same name doesn't replace it.
        XCTAssertEqual(result.recent.items.map(\.id), [measured.id, serving.id])
        XCTAssertEqual(result.recent.limit, 2)

        // Never the best match, even alone, but AI isn't asked for a food you have.
        let only = logged("Xyzzy casserole", 1, "serving")
        let alone = await search("xyzzy casserole", library: [only])
        XCTAssertNil(alone.best)
        XCTAssertEqual(alone.recent.items.map(\.id), [only.id])
        XCTAssertFalse(alone.needsAI)

        // Saved foods keep their place whatever they are measured in.
        let saved = CanopyFood(id: "saved", name: "Fried rice", calories: 400, nutrients: [:], servingAmount: 1, servingUnit: "serving", origin: .saved(UUID()))
        let kept = await search("fried rice", library: [saved])
        XCTAssertEqual(kept.best?.id, "saved")
        XCTAssertFalse(logged("Taco", 2, "taco").isUnmeasuredRecent)
        XCTAssertFalse(logged("Soup", 1, "cup").isUnmeasuredRecent)
    }

    func testCatalogQueries() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "CommonFoods", withExtension: "tsv"))
        let rows = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        let picks = rows.filter { $0.first == "@" }
        var count = 0
        for line in picks {
            let fields = line.dropFirst().split(separator: "\t")
            let query = String(fields[0])
            let result = await search(query)
            XCTAssertEqual(result.best?.id, fields[1].split(separator: " ").first.map(String.init), query)
            XCTAssertFalse(result.needsAI, query)
            let missing = await search(query + " with xyzzy")
            XCTAssertTrue(missing.needsAI, query)
            count += 2
        }
        XCTAssertGreaterThan(count, 300)
    }

    // MARK: Brand filters

    private func own(_ name: String, isSaved: Bool = true) -> CanopyFood {
        CanopyFood(name: name, calories: 100, nutrients: [:], servingAmount: 100, servingUnit: "g", origin: isSaved ? .saved(UUID()) : .logged(nil))
    }

    private func learned(_ foods: [CanopyFood]) async -> CanopyCommonSearch {
        let common = CanopyCommonSearch()
        common.learnBrands(of: foods)
        for _ in 0..<500 where common.ownBrands.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        return common
    }

    func testOnlyBrandsYouHaveFoodsFromBecomeFilters() async {
        let common = await learned([own("Great Value Cottage Cheese"), own("Kirkland Signature Chicken Breast"), own("Quest Bar"), own("Silk Almond Milk")])
        XCTAssertEqual(common.filter(in: "great value ")?.brand, "Great Value")
        XCTAssertEqual(common.filter(in: "Great Value cottage")?.rest, "cottage")
        XCTAssertNil(common.filter(in: "great value"))
        XCTAssertEqual(common.filter(in: "great value", submitted: true)?.brand, "Great Value")
        XCTAssertNil(common.filter(in: "chobani "))
        XCTAssertNil(common.filter(in: "chobani", submitted: true))
        // Also ordinary words, so only Search makes them a filter.
        XCTAssertNil(common.filter(in: "silk "))
        XCTAssertEqual(common.filter(in: "silk", submitted: true)?.brand, "Silk")
        XCTAssertEqual(common.filter(in: "quest", submitted: true)?.brand, "Quest")
        // Restaurants always do.
        XCTAssertEqual(common.filter(in: "dunkin ")?.brand, "Dunkin'")
        common.scope = "Kirkland Signature"
        common.typedName = "kirkland "
        XCTAssertEqual(common.completeName(with: "signature "), "")
    }

    func testFilterShowsYourFoods() async {
        let foods = [own("Dunkin' Iced Latte"), own("Dunkin' Glazed Donut", isSaved: false), own("Iced Latte"), own("Great Value Cottage Cheese"), own("Chipotle Chicken Bowl")]
        let common = await learned(foods)
        common.scope = "Dunkin'"
        await common.search("")
        var found = common.ownFoods(in: foods, matching: "")
        XCTAssertEqual(found.saved.items.map(\.name), ["Dunkin' Iced Latte"])
        XCTAssertEqual(found.recent.items.map(\.name), ["Dunkin' Glazed Donut"])
        XCTAssertGreaterThan(common.menu.count, 50)
        // The restaurant's own name doesn't count as a match.
        XCTAssertTrue(common.ownFoods(in: foods, matching: "du").saved.items.isEmpty)
        XCTAssertEqual(common.ownFoods(in: foods, matching: "latte").saved.items.count, 1)

        common.scope = "Great Value"
        await common.search("cottage cheese")
        found = common.ownFoods(in: foods, matching: "cottage cheese")
        XCTAssertEqual(found.saved.items.count, 1)
        XCTAssertTrue(common.menu.isEmpty)
        XCTAssertTrue(common.plainFoods(beside: found, matching: "cottage cheese").items.contains { $0.name == "Cottage cheese" })
        XCTAssertFalse(common.needsAI("cottage cheese", library: foods))
        XCTAssertTrue(common.needsAI("salsa", library: foods))
        common.scope = "Chipotle"
        XCTAssertEqual(common.ownFoods(in: foods, matching: "").saved.items.count, 1)
    }
}
