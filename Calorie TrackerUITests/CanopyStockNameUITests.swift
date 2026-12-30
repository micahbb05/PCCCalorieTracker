import XCTest

/// A label AI couldn't name shows "Nutrition Facts Scan" behind an empty field, so a name can be typed straight away.
final class CanopyStockNameUITests: XCTestCase {
    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor
    func testTypingReplacesTheStockName() {
        continueAfterFailure = false
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let today = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        let food: [String: Any] = [
            "id": UUID().uuidString, "name": "Nutrition Facts Scan", "calories": 200, "nutrientValues": ["g_protein": 7], "servingAmount": 100,
            "servingUnit": "g", "createdAt": Date().addingTimeInterval(-3).timeIntervalSinceReferenceDate, "mealGroup": "lunch",
        ]
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO",
            "-dailyEntryArchiveData", quoted([today: [food]]),
        ]
        app.launch()
        let deny = app.buttons["Don’t Allow"].firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }

        func row(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch }
        // The serving button covers the middle of the row. The row opens the amount, which leads to the whole food.
        func open(_ name: String) {
            row(name).coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
            let edit = app.buttons["Edit food"].firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: 5))
            edit.tap()
        }
        let name = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Nutrition Facts Scan'")).firstMatch
        let save = app.buttons["Save"].firstMatch

        // Saved without typing, it keeps the name.
        XCTAssertTrue(row("Nutrition Facts Scan").waitForExistence(timeout: 10))
        open("Nutrition Facts Scan")
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row("Nutrition Facts Scan").waitForExistence(timeout: 5))

        // The far end and the top edge of the row start typing too.
        open("Nutrition Facts Scan")
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width - 28, dy: name.frame.minY - 5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("Protein Bar\n")
        save.tap()
        XCTAssertTrue(row("Protein Bar").waitForExistence(timeout: 5))
        XCTAssertFalse(row("Nutrition Facts Scan").exists)
    }
}
