import XCTest

/// A food logged several times shares a row on Today, which opens in place to show each log.
final class CanopyGroupedFoodsUITests: XCTestCase {
    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element)", line: line)
        element.tap()
    }

    @MainActor
    func testLogsOpenInPlace() {
        continueAfterFailure = false
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let today = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        func food(_ grams: Int, _ calories: Int, secondsAgo: Double) -> [String: Any] {
            ["id": UUID().uuidString, "name": "Cheese Pizza", "calories": calories, "nutrientValues": ["g_protein": 7], "servingAmount": grams,
             "servingUnit": "g", "createdAt": Date().addingTimeInterval(-secondsAgo).timeIntervalSinceReferenceDate, "mealGroup": "lunch"]
        }
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO",
            "-dailyEntryArchiveData", quoted([today: [food(100, 200, secondsAgo: 3), food(50, 100, secondsAgo: 2)]]),
        ]
        app.launch()
        let deny = app.buttons["Don’t Allow"].firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }

        let row = app.buttons.matching(NSPredicate(format: "label == 'Cheese Pizza'")).firstMatch
        let logs = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cheese Pizza, '"))
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.value as? String, "150 g, 300 calories")
        XCTAssertEqual(logs.count, 0)
        row.tap()
        XCTAssertTrue(logs.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(logs.count, 2)

        // A log opens its amount, and the logs stay open after.
        logs.firstMatch.tap()
        let amount = app.textFields["Amount"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "100")
        app.typeText("200")
        tap(app.buttons["Done"].firstMatch)
        XCTAssertTrue(amount.waitForNonExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, "250 g, 500 calories")
        XCTAssertEqual(logs.count, 2)

        // One log left is a food like any other.
        logs.element(boundBy: 1).swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        if delete.waitForExistence(timeout: 2) { delete.tap() }
        XCTAssertTrue(logs.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, "400 calories")
    }
}
