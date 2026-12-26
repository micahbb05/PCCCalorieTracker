import XCTest
@testable import Calorie_Tracker

/// PCC's dining hall menus on the Add page.
@MainActor
final class CanopyMenuTests: XCTestCase {
    private var file: URL!
    private let lunch = CanopyMenuStore.Key(venue: .fourWinds, meal: .lunch)

    override func setUp() { file = .temporaryDirectory.appending(path: "\(UUID()).json") }
    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    private func item(_ name: String, _ calories: Int?, _ amount: Double = 1, _ unit: String = "serving", id: String = "1") -> MenuItem {
        MenuItem(id: id, name: name, calories: calories ?? 0, nutrientValues: calories.map { ["calories": $0, "g_protein": 20] } ?? [:], servingAmount: amount, servingUnit: unit)
    }

    private func menu(_ name: String, _ items: MenuItem...) -> NutrisliceMenu {
        NutrisliceMenu(lines: [MenuLine(id: "a", name: name, items: items)], nutrientNullRateByKey: [:])
    }

    func testLineNameAndNumber() throws {
        let numbered = try XCTUnwrap(CanopyMenuLine.lines(in: menu("Line 2 - Montreal Chicken", item("Montreal Chicken", 136, 4, "oz"))).first)
        XCTAssertEqual(numbered.name, "Montreal Chicken")
        XCTAssertEqual(numbered.number, "Line 2")
        let plain = try XCTUnwrap(CanopyMenuLine.lines(in: menu("Fresh Fruit", item("Banana", 100))).first)
        XCTAssertEqual(plain.name, "Fresh Fruit")
        XCTAssertNil(plain.number)
    }

    func testMissingCaloriesAreNotZero() throws {
        let line = try XCTUnwrap(CanopyMenuLine.lines(in: menu("Sides", item("Chips", nil), item("Mustard", 0, 1, "tsp"), item("Closed", nil))).first)
        XCTAssertEqual(line.unlisted, ["Chips"])
        XCTAssertEqual(line.foods.map(\.name), ["Mustard"])
        XCTAssertNil(line.foods[0].nutrients["calories"])
        XCTAssertEqual(line.foods[0].nutrients["g_protein"], 20)
        XCTAssertTrue(CanopyMenuLine.lines(in: menu("Closed", item("Closed", nil))).isEmpty)
    }

    func testServings() {
        func text(_ amount: Double, _ unit: String) -> String {
            let serving = CanopyMenuServing(amount: amount, unit: unit)
            return CanopyUnit(serving.unit).text(serving.amount)
        }
        XCTAssertEqual(text(4, "oz"), "4 oz")
        XCTAssertEqual(text(4, "oz patty"), "1 patty")
        XCTAssertEqual(text(0.25, "oz pk"), "1 package")
        XCTAssertEqual(text(4, "tomatoe"), "4 tomatoes")
        XCTAssertEqual(text(1, "tomatoe"), "1 tomato")
        XCTAssertEqual(text(7, "leaf"), "7 leaves")
        XCTAssertEqual(text(0.01, "piece"), "1 piece")
        XCTAssertEqual(text(0.25, "cups"), "0.25 cups")
        XCTAssertEqual(text(0.04, "oz"), "0.04 oz")
        XCTAssertEqual(text(6, "sub"), "1 6-inch sub")
        XCTAssertEqual(text(1, "sub"), "1 sub")
        XCTAssertEqual(CanopyMenuServing(amount: 4, unit: "oz patty").metric?.amount, 4)
    }

    func testWholeBagAsksForAnAmount() {
        let food = CanopyFood(item("Steamed Brussels Sprouts", 1650, 4, "lb bag"), named: "Steamed Brussels Sprouts")
        XCTAssertTrue(food.asksAmount)
        XCTAssertEqual(CanopyPortion(food).amount, 4)
        XCTAssertEqual(CanopyPortion(food).calories, 103)
        XCTAssertFalse(CanopyFood(item("Montreal Chicken", 136, 4, "oz"), named: "Montreal Chicken").asksAmount)
    }

    func testDownloadsOnceADay() async {
        var day = "2026-12-09", downloads = 0
        let fetch: (CanopyMenuStore.Key) async throws -> NutrisliceMenu = { [menu = menu("Line 1 - Pizza", item("Cheese Pizza", 258))] _ in
            downloads += 1
            return menu
        }
        let store = CanopyMenuStore(file: file, today: { day }, fetch: fetch)
        await store.load(lunch)
        await store.load(lunch)
        XCTAssertEqual(store.foods(of: lunch).map(\.name), ["Cheese Pizza"])
        XCTAssertEqual(downloads, 1)
        // Opening the app again uses what was kept.
        let reopened = CanopyMenuStore(file: file, today: { day }, fetch: fetch)
        await reopened.load(lunch)
        XCTAssertEqual(reopened.foods(of: lunch).count, 1)
        XCTAssertEqual(downloads, 1)
        day = "2026-12-10"
        await reopened.load(lunch)
        XCTAssertEqual(downloads, 2)
    }

    func testClosedAndFailed() async {
        var error: Error = NutrisliceMenuError.networkFailure, tries = 0
        let store = CanopyMenuStore(file: file, today: { "2026-12-26" }) { _ in tries += 1; throw error }
        await store.load(lunch)
        guard case .failed = store.state(of: lunch) else { return XCTFail("Should have failed") }
        await store.load(lunch, retries: false)
        XCTAssertEqual(tries, 1)
        error = NutrisliceMenuError.noMenuAvailable(reason: "Closed for Christmas Break")
        await store.load(lunch)
        guard case let .closed(reason) = store.state(of: lunch) else { return XCTFail("Should be closed") }
        XCTAssertEqual(reason, "Closed for Christmas Break")
        await store.load(lunch)
        XCTAssertEqual(tries, 2)
    }
}
