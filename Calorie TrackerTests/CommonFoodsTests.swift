import CryptoKit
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

    func testFoodsAreWeighedAndMeatIsInOunces() async throws {
        for (text, amount, unit) in [("broccoli", 91, "g"), ("banana", 118, "g"), ("chicken breast", 3, "oz"), ("salmon", 3, "oz")] as [(String, Double, String)] {
            let food = CanopyFood(try await unwrapped(text))
            XCTAssertEqual(food.servingUnit, unit, text)
            XCTAssertEqual(food.usualAmount, amount, text)
        }
        let milk = CanopyFood(try await unwrapped("whole milk"))
        XCTAssertEqual(milk.servingUnit, "fl oz")
    }

    func testTheSameFoodCanBeCountedMeasuredOrWeighed() async throws {
        let banana = CanopyFood(try await unwrapped("banana"))
        let two = try XCTUnwrap(CanopyTypedAmount("2 bananas")?.applied(to: banana))
        XCTAssertEqual(two.servingUnit, "banana")
        XCTAssertEqual(two.usualAmount, 2)
        XCTAssertEqual(Double(CanopyPortion(two).calories), Double(CanopyPortion(banana).calories) * 2, accuracy: 1)
        let large = try XCTUnwrap(CanopyTypedAmount("1 large banana")?.applied(to: banana))
        XCTAssertGreaterThan(CanopyPortion(large).calories, CanopyPortion(banana).calories)

        let egg = CanopyFood(try await unwrapped("eggs"))
        let eggs = try XCTUnwrap(CanopyTypedAmount("3 eggs")?.applied(to: egg))
        XCTAssertEqual(CanopyPortion(eggs).calories, 215)
        let toast = CanopyFood(try await unwrapped("egg sandwich"))
        XCTAssertNil(CanopyTypedAmount("3 eggs")?.applied(to: toast))
        let whole = CanopyFood(try await unwrapped("whole milk"))
        let milk = try XCTUnwrap(CanopyTypedAmount("8 oz milk")?.applied(to: whole))
        XCTAssertEqual(milk.servingUnit, "fl oz")

        let found = await results("chick fil a sandwich").restaurantFoods
        let sandwich = CanopyFood(try XCTUnwrap(found.first { $0.entries[0].name == "Chicken Sandwich" }).entries[0])
        XCTAssertEqual(sandwich.servingUnit, "sandwich")
        XCTAssertEqual(CanopyTypedAmount("3 chick fil a sandwiches")?.applied(to: sandwich)?.usualAmount, 3)
        let weighed = try XCTUnwrap(CanopyTypedAmount("183 g chick fil a sandwich")?.applied(to: sandwich))
        XCTAssertEqual(CanopyPortion(weighed).calories, CanopyPortion(sandwich).calories)
    }

    func testPluralsOfWordsEndingInIe() {
        XCTAssertEqual(["cookies", "brownies", "berries", "sandwiches", "slices", "potatoes"].map(CanopyTypedAmount.singular), ["cookie", "brownie", "berry", "sandwich", "slice", "potato"])
    }

    func testChangingTheUnitUsesWhatTheFoodWeighs() async throws {
        let banana = CanopyFood(try await unwrapped("banana"))
        let options = CanopyUnitOptions(amount: 236, unit: "g", servingSize: 118, known: banana.units)
        XCTAssertEqual(options.choices.prefix(3), ["banana", "oz", "cup"])
        XCTAssertEqual(options.amount(in: "banana"), 2)
        XCTAssertEqual(options.converted(to: "bananas"), 2)
        let back = CanopyUnitOptions(amount: 2, unit: "banana", servingSize: 1, known: banana.units)
        XCTAssertEqual(back.amount(in: "g"), 236)
        XCTAssertFalse(back.choices.contains("banana"))
    }

    func testImpossibleWeightsCannotBeUsed() async throws {
        let found = await results("wendys sugar cookie").restaurantFoods
        let cookie = CanopyFood(try XCTUnwrap(found.first).entries[0])
        XCTAssertNil(cookie.units)
        XCTAssertNil(CanopyTypedAmount("50 g sugar cookie")?.applied(to: cookie))
        XCTAssertEqual(CanopyTypedAmount("2 sugar cookies")?.applied(to: cookie)?.usualAmount, 2)
    }

    // MARK: Updates

    private func list(_ change: (String) -> String = { $0 }) throws -> Data {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "CommonFoods", withExtension: "tsv"))
        let text = try String(contentsOf: url, encoding: .utf8)
        return Data(change(text.replacing(#/^#v \d+/#, with: "#v 2099010101")).utf8)
    }

    private func update(_ data: Data, status: Int = 200, hash: String? = nil, to file: URL) async throws -> CommonFoods? {
        let hash = hash ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return try await CommonFoodsUpdate.check(against: 2026122601, saveTo: file) { request in
            XCTAssertEqual(request.url?.query(), "version=2026122601&format=2")
            return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["X-Food-List-SHA256": hash])!)
        }
    }

    func testANewerListIsSavedAndSearched() async throws {
        let file = URL.temporaryDirectory.appending(path: "\(UUID()).tsv")
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try list { $0.replacingOccurrences(of: "\tBroccoli\t\t\te\t", with: "\tBroccoli from the server\t\t\te\t") }
        let updated = try await update(data, to: file)
        let foods = try XCTUnwrap(updated)
        XCTAssertEqual(foods.version, 2_099_010_101)
        XCTAssertTrue(foods.search("broccoli").foods.contains { $0.name == "Broccoli from the server" })
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testOnlyChangesAreDownloadedAndTheWholeListWhenTheyDoNotFit() async throws {
        let file = URL.temporaryDirectory.appending(path: "\(UUID()).tsv")
        defer { try? FileManager.default.removeItem(at: file) }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "CommonFoods", withExtension: "tsv"))
        let base = try Data(contentsOf: url), next = try list()
        let lines = base.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).count
        let changes = Data("+#v 2099010101\n=1 \(lines - 1)".utf8)
        XCTAssertEqual(FoodListChanges.apply(changes, to: base), next)
        for bad in ["=0 \(lines + 1)", "=-1 2", "=5", "Apple", "=\(Int.max) 1"] {
            XCTAssertNil(FoodListChanges.apply(Data(bad.utf8), to: base), bad)
        }

        let hash = SHA256.hash(data: next).map { String(format: "%02x", $0) }.joined()
        for sent in [changes, Data("+#v 2099010101\n=2 5".utf8)] {
            var queries: [String?] = []
            let foods = try await CommonFoodsUpdate.check(against: 5, expecting: 2_099_010_101, base: base, saveTo: file) { request in
                queries.append(request.url?.query())
                let isChanges = queries.count == 1
                let headers = ["X-Food-List-SHA256": hash].merging(isChanges ? ["X-Food-List-Changes-From": "5"] : [:]) { $1 }
                return (isChanges ? sent : next, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!)
            }
            XCTAssertEqual(foods?.version, 2_099_010_101)
            XCTAssertEqual(try Data(contentsOf: file), next)
            XCTAssertEqual(queries.first, "version=5&format=2&changes=1&expected=2099010101")
            XCTAssertEqual(queries.count, sent == changes ? 1 : 2)
        }
    }

    func testABadListIsNeverSaved() async throws {
        let file = URL.temporaryDirectory.appending(path: "\(UUID()).tsv")
        let whole = try list(), cut = Data(whole.prefix(whole.count / 2))
        for (data, status, hash) in [(whole, 200, "wrong"), (cut, 200, nil), (whole, 500, nil), (Data("<html>".utf8), 200, nil)] as [(Data, Int, String?)] {
            do {
                _ = try await update(data, status: status, hash: hash, to: file)
                XCTFail("Took a bad list")
            } catch {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path()))
        }
        let current = try await update(Data(), status: 204, to: file)
        XCTAssertNil(current)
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
