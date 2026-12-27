import XCTest

/// Searches by restaurant and by brand with foods of your own from them, keeping a picture of each.
final class CanopyBrandFilterUITests: XCTestCase {
    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor
    func testBrandFilters() {
        continueAfterFailure = false
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let today = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        // A straight apostrophe would end the launch argument early.
        func saved(_ name: String, _ calories: Int, _ amount: Double, _ unit: String) -> [String: Any] {
            ["id": UUID().uuidString, "name": name, "calories": calories, "nutrientValues": ["g_protein": 10], "servingAmount": amount,
             "servingUnit": unit, "createdAt": 780_000_000, "lastUsedAt": 780_000_000]
        }
        func logged(_ name: String, _ calories: Int, _ amount: Double, _ unit: String) -> [String: Any] {
            ["id": UUID().uuidString, "name": name, "calories": calories, "nutrientValues": ["g_protein": 5], "servingAmount": amount,
             "servingUnit": unit, "createdAt": Date().addingTimeInterval(-60).timeIntervalSinceReferenceDate, "mealGroup": "breakfast"]
        }
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-recipesData", "\"[]\"",
            "-quickAddFoodsData", quoted([
                saved("Dunkin’ Iced Latte", 290, 14, "fl oz"), saved("Dunkin’ Sausage, Egg & Cheese Wake-Up Wrap", 290, 1, "wrap"),
                saved("Great Value Cottage Cheese", 90, 113, "g"), saved("Great Value Large Eggs", 70, 1, "egg"),
                saved("Chobani Vanilla Greek Yogurt", 140, 170, "g"),
            ]),
            "-dailyEntryArchiveData", quoted([today: [
                logged("Dunkin’ Glazed Donut", 260, 1, "donut"), logged("Great Value Shredded Cheddar Cheese", 110, 28, "g"),
            ]]),
        ]
        app.launch()
        let add = app.buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 90))
        let deny = app.buttons["Don’t Allow"].firstMatch
        if deny.waitForExistence(timeout: 4) { deny.tap() }
        add.tap()

        search("dunkin ", in: app, filter: "Dunkin'", shows: "Dunkin’ Iced Latte")
        XCTAssertTrue(app.buttons["Dunkin’ Glazed Donut"].firstMatch.exists)
        picture("1 dunkin")
        search("dunkin latte", in: app, filter: "Dunkin'", shows: "Dunkin’ Iced Latte")
        picture("2 dunkin latte")
        search("great value ", in: app, filter: "Great Value", shows: "Great Value Cottage Cheese")
        picture("3 great value")
        search("great value cottage cheese", in: app, filter: "Great Value", shows: "Great Value Cottage Cheese")
        XCTAssertTrue(app.buttons["Cottage cheese"].firstMatch.waitForExistence(timeout: 10))
        picture("4 great value cottage cheese")
        search("chobani ", in: app, filter: "Chobani", shows: "Chobani Vanilla Greek Yogurt")
        picture("5 chobani")
        search("taco bell ", in: app, filter: "Taco Bell", shows: nil)
        picture("6 taco bell, nothing saved")
        search("kirkland ", in: app, filter: nil, shows: nil)
        picture("7 kirkland, nothing saved")
    }

    @MainActor
    private func search(_ text: String, in app: XCUIApplication, filter: String?, shows result: String?) {
        let clear = app.buttons["Clear"].firstMatch
        if clear.exists { clear.tap() }
        let remove = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove ' AND label ENDSWITH ' filter'")).firstMatch
        if remove.exists { remove.tap() }
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
        if let filter { XCTAssertTrue(app.buttons["Remove \(filter) filter"].firstMatch.waitForExistence(timeout: 20), filter) }
        if let result { XCTAssertTrue(app.buttons[result].firstMatch.waitForExistence(timeout: 20), result) }
        if filter == nil { XCTAssertFalse(remove.waitForExistence(timeout: 2)) }
    }

    @MainActor
    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 1.5)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
