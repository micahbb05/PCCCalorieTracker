import XCTest

/// Turns on net carbs, reads it on Today, fills in missing fiber, and edits a food it is worked out from.
final class NetCarbsUITests: XCTestCase {
    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor
    private func launch(tracking tracked: [String]) -> XCUIApplication {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let today = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        func food(_ name: String, _ calories: Int, _ nutrients: [String: Int]) -> [String: Any] {
            ["id": UUID().uuidString, "name": name, "calories": calories, "nutrientValues": nutrients, "servingAmount": 1,
             "servingUnit": "serving", "createdAt": Date().addingTimeInterval(-60).timeIntervalSinceReferenceDate, "mealGroup": "lunch"]
        }
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-caloriePlanningModeRaw", "calorieBased", "-goalTypeRaw", "deficit", "-deficitCalories", "400",
            "-manualBMRCalories", "2150", "-nutrientGoalsData", quoted(["g_protein": 150, "g_net_carbs": 120, "g_carbs": 200, "g_fat": 70]),
            "-trackedNutrientsData", quoted(tracked),
            "-dailyEntryArchiveData", quoted([today: [
                food("Burrito Bowl", 620, ["g_protein": 42, "g_carbs": 58, "g_fat": 22]),
                food("Protein Bar", 200, ["g_protein": 20, "g_carbs": 24, "g_fat": 8, "g_fiber": 10]),
            ]]),
        ]
        app.launch()
        let deny = app.buttons["Don’t Allow"].firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }
        return app
    }

    @MainActor
    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element)", line: line)
        element.tap()
    }

    @MainActor
    private func find(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    @MainActor
    func testMissingFiberAndEditing() {
        continueAfterFailure = false
        let app = launch(tracking: ["g_protein", "g_carbs", "g_net_carbs", "g_fat"])
        let net = app.buttons["Net Carbs"].firstMatch
        XCTAssertTrue(net.waitForExistence(timeout: 15))
        XCTAssertEqual(net.value as? String, "up to 72 of 120 g")
        picture("net-today")
        net.tap()
        XCTAssertTrue(find("24 carbs \u{2212} 10 fiber", in: app).waitForExistence(timeout: 5))
        picture("net-sources")
        tap(app.buttons["Add fiber to Burrito Bowl"].firstMatch)
        app.typeText("11")
        tap(app.buttons["Save"].firstMatch)
        XCTAssertTrue(find("58 carbs \u{2212} 11 fiber", in: app).waitForExistence(timeout: 5))
        picture("net-filled")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertTrue(find("58 carbs \u{2212} 11 fiber", in: app).waitForNonExistence(timeout: 10))
        // The sheet leaves the list before it has finished sliding away.
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(net.value as? String, "61 of 120 g")

        // A tap opens the amount; everything else is one step further.
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Protein Bar'")).firstMatch)
        tap(app.buttons["Edit food"])
        let fiber = app.textFields.matching(NSPredicate(format: "label BEGINSWITH 'Fiber'")).firstMatch
        XCTAssertTrue(fiber.waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["Net Carbs"].exists)
        XCTAssertTrue(app.staticTexts["Net Carbs, 14"].exists)
        picture("net-editor")
        fiber.tap()
        Thread.sleep(forTimeInterval: 0.5)
        app.typeText("4")
        XCTAssertTrue(app.staticTexts["Net Carbs, 20"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTurnsOnInTheList() {
        continueAfterFailure = false
        let app = launch(tracking: ["g_protein"])
        tap(app.buttons["Goals"].firstMatch)
        let choose = app.buttons["Choose nutrients"].firstMatch
        for _ in 0..<6 where !(choose.exists && choose.isHittable) { app.swipeUp() }
        tap(choose)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Net Carbs'")).firstMatch
        tap(row)
        XCTAssertTrue(row.isSelected)
        picture("net-picker")
    }
}
