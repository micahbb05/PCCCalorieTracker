import XCTest

/// Cooks from a recipe's steps, keeping a picture of each part.
final class CanopyCookingUITests: XCTestCase {
    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        func ingredient(_ name: String, _ calories: Int, _ amount: Double, _ unit: String) -> [String: Any] {
            ["id": UUID().uuidString, "name": name, "baseCalories": calories, "baseNutrients": ["g_protein": 10],
             "baseServingAmount": amount, "servingUnit": unit, "logMultiplier": 1]
        }
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += extra + [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0",
            "-recipesData", quoted([[
                "id": UUID().uuidString, "name": "Chicken Rice Bowl", "servingAmount": 2, "servingUnit": "serving",
                "createdAt": 780_000_000, "lastUsedAt": 780_000_000,
                "ingredients": [
                    ingredient("Chicken Thighs", 600, 340, "g"), ingredient("Jasmine Rice, dry", 540, 150, "g"),
                    ingredient("Broccoli", 60, 2, "cup"), ingredient("Sesame Oil", 80, 10, "ml"),
                ],
                "steps": [
                    "Rinse the rice, then simmer it covered for 15 minutes.",
                    "Slice the chicken and sear it in the sesame oil for 8 to 10 minutes.",
                    "Add the broccoli and toss for 10 seconds.", "Spoon everything over the rice.",
                ],
                "link": "https://example.com/bowl",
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
    private func button(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func tap(_ button: XCUIElement, _ line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(button)", line: line)
        button.tap()
    }

    @MainActor
    private func openSteps(in app: XCUIApplication, isLarge: Bool = false) {
        tap(app.buttons["Add"].firstMatch)
        // The shelves become a menu at large text sizes.
        let shelves = button("Foods, Recent", in: app)
        if isLarge { tap(shelves) }
        tap(button("Recipes", in: app))
        // Not the bar of a timer left from another test.
        tap(app.buttons.matching(NSPredicate(
            format: "label CONTAINS 'Chicken Rice Bowl' AND NOT label CONTAINS ':' AND NOT label CONTAINS 'Done'"
        )).firstMatch)
        let row = button("How to make it", in: app)
        // The Log button covers it at first.
        if isLarge, row.waitForExistence(timeout: 5) { app.swipeUp() }
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        tap(row)
    }

    @MainActor
    func testCookingFromTheSteps() {
        continueAfterFailure = false
        let app = launch()
        openSteps(in: app)
        // The recipe makes two servings.
        XCTAssertTrue(app.staticTexts["2 servings"].waitForExistence(timeout: 15))
        XCTAssertTrue(button("chicken\u{00A0}340\u{00A0}g", in: app).exists)
        picture("cook-steps")
        tap(app.buttons["More"].firstMatch)
        XCTAssertTrue(button("chicken\u{00A0}510\u{00A0}g", in: app).waitForExistence(timeout: 15))
        tap(app.buttons["Start 15 min timer"].firstMatch)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 15) { allow.tap() }
        tap(app.buttons["Start 10 sec timer"].firstMatch)
        tap(button("Step 2.", in: app))
        picture("cook-timer")
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '10 sec timer is done'")).firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        picture("cook-timer-alert")
        tap(button("10 sec done", in: app))
        tap(app.buttons["Clear timer"].firstMatch)
        XCTAssertTrue(app.buttons["Start 10 sec timer"].waitForExistence(timeout: 15))
        tap(app.buttons["Done"].firstMatch)
        picture("cook-recipe")
        tap(button("How to make it", in: app))
        XCTAssertTrue(app.staticTexts["3 servings"].waitForExistence(timeout: 15))
        XCTAssertTrue(button("Step 2.", in: app).isSelected)
        XCTAssertFalse(app.buttons["Start 15 min timer"].exists)
        tap(button("Step 1.", in: app))
        tap(app.buttons["Done"].firstMatch)
        XCTAssertTrue(button("2 of 4", in: app).waitForExistence(timeout: 15))
        picture("cook-recipe-done")
    }

    @MainActor
    func testTimersOutsideTheRecipe() {
        continueAfterFailure = false
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let app = launch()
        openSteps(in: app)
        tap(app.buttons["Start 15 min timer"].firstMatch)
        let allow = springboard.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 10) { allow.tap() }
        tap(app.buttons["Start 10 sec timer"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '0:'")).firstMatch)
        XCTAssertTrue(app.buttons["Stop timer"].firstMatch.waitForExistence(timeout: 5))
        picture("timer-menu")
        tap(app.buttons["Add 1 minute"].firstMatch)

        // The bar above the tabs leads back to the steps.
        tap(app.buttons["Done"].firstMatch)
        tap(app.buttons["Cancel"].firstMatch)
        let bar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chicken Rice Bowl' AND label CONTAINS ':'")).firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        picture("timer-bar")
        bar.tap()
        XCTAssertTrue(app.navigationBars["How to make it"].waitForExistence(timeout: 10))
        tap(app.buttons["Done"].firstMatch)

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        picture("timer-island")
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.005))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)))
        let add = springboard.buttons["Add 1 minute"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        picture("timer-card")
        // With the app closed, the card says when a timer is done. iOS waits at least two minutes to change it.
        let clear = springboard.buttons["Clear timer"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 150))
        picture("timer-card-done")
        add.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 10))
        picture("timer-card-added")
        let stop = springboard.buttons["Stop timer"].firstMatch
        stop.tap()
        Thread.sleep(forTimeInterval: 2)
        picture("timer-card-stopped")
        XCTAssertTrue(stop.exists)
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testLargeText() {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        openSteps(in: app, isLarge: true)
        XCTAssertTrue(app.staticTexts["2 servings"].waitForExistence(timeout: 15))
        picture("cook-large")
    }
}
