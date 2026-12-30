import XCTest

/// Swiping down with the keyboard open closes only the keyboard, except from the very top of the serving selector.
final class KeyboardSwipeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPadServingTapAwayAndRefocus() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        launch()
        let done = openServingSelector()
        let field = app.textFields["Amount"].firstMatch
        let title = app.staticTexts["Test Chicken"].firstMatch
        for _ in 0..<2 {
            title.tap()
            assertKeyboardCloses()
            XCTAssertTrue(done.isHittable)
            XCTAssertFalse(field.exists, "A dismissed amount must not remain selectable")
            app.buttons["Amount"].firstMatch.tap()
            assertKeyboardOpens()
            XCTAssertTrue(field.exists)
        }
    }

    @MainActor
    func testServingSelector() {
        launch()
        let done = openServingSelector()

        // From the middle: only the keyboard.
        swipeDown(fromY: app.staticTexts["g"].firstMatch.frame.midY)
        assertKeyboardCloses()
        XCTAssertTrue(done.isHittable, "The selector should stay open")

        // From the Done button: the button must not fire.
        tapAmount()
        assertKeyboardOpens()
        swipeDown(fromY: done.frame.midY)
        assertKeyboardCloses()
        XCTAssertTrue(done.isHittable, "Swiping from Done should not press it")

        // From the top: the whole selector.
        tapAmount()
        assertKeyboardOpens()
        swipeDown(fromY: app.buttons["165 cal"].firstMatch.frame.minY - 34, distance: 480, velocity: .fast)
        XCTAssertTrue(done.waitForNonExistence(timeout: 4), "The selector should close")
    }

    @MainActor
    func testManualEntrySheet() {
        launch()
        app.buttons["Enter manually"].tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        let calories = app.textFields["Calories"].firstMatch
        calories.tap()
        assertKeyboardOpens()

        // From the rows, then from the header. The system's AutoFill bubble sits just under the number.
        swipeDown(fromY: app.staticTexts["Meal"].firstMatch.frame.midY)
        assertKeyboardCloses()
        XCTAssertTrue(cancel.isHittable, "The sheet should stay open")

        calories.tap()
        assertKeyboardOpens()
        swipeDown(fromY: calories.frame.midY)
        assertKeyboardCloses()
        XCTAssertTrue(cancel.isHittable, "The sheet should stay open")

        // From the very top, and slanted: still only the keyboard.
        for (y, slant) in [(cancel.frame.minY - 4, 0.0), (cancel.frame.maxY + 6, 0.0), (calories.frame.midY, 170.0)] {
            calories.tap()
            assertKeyboardOpens()
            swipeDown(fromY: y, distance: slant == 0 ? 500 : 420, slant: slant)
            assertKeyboardCloses()
            XCTAssertTrue(cancel.isHittable, "The sheet should stay open")
        }

        // With the keyboard gone, the sheet swipes closed as usual.
        swipeDown(fromY: cancel.frame.minY - 4, distance: 500)
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 4), "The sheet should close")
    }

    @MainActor
    func testExerciseSheet() {
        launch()
        app.buttons["Today"].firstMatch.tap()
        let exercise = app.buttons["Add exercise"].firstMatch
        for _ in 0..<8 where !exercise.isHittable { app.swipeUp(velocity: .slow) }
        exercise.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        let field = app.textFields.element(boundBy: app.textFields.count - 1)
        field.tap()
        assertKeyboardOpens()
        swipeDown(fromY: cancel.frame.maxY + 60)
        assertKeyboardCloses()
        XCTAssertTrue(cancel.isHittable, "The sheet should stay open")
    }

    @MainActor
    func testSearchKeepsItsText() {
        launch()
        let search = app.textFields["Search or describe"].firstMatch
        search.tap()
        assertKeyboardOpens()
        // typeText acts as a hardware keyboard, which hides the one on screen.
        for key in ["C", "h", "i"] { app.keys[key].tap() }
        let typed = app.textFields.firstMatch
        swipeDown(fromY: typed.frame.maxY + 60)
        assertKeyboardCloses()
        XCTAssertEqual(typed.value as? String, "Chi")
    }

    // MARK: - Steps

    @MainActor
    private func tapAmount() {
        if UIDevice.current.userInterfaceIdiom == .pad {
            app.buttons["Amount"].firstMatch.tap()
        } else {
            app.textFields["Amount"].tap()
        }
    }

    @MainActor
    private func launch() {
        let foods = """
        [{"id":"6F0E1B52-2E0B-4C0B-9E2B-0A1B2C3D4E5F","name":"Test Chicken","calories":165,\
        "nutrientValues":{"g_protein":31},"servingAmount":100,"servingUnit":"g","createdAt":800000000,"lastUsedAt":800000000}]
        """
        // Quoted, or the launch argument is read as a list instead of text.
        let quoted = "\"" + foods.replacingOccurrences(of: "\"", with: "\\\"") + "\""
        app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += ["-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-quickAddFoodsData", quoted]
        app.launch()
        let deny = app.buttons["Don’t Allow"].firstMatch
        if deny.waitForExistence(timeout: 4) { deny.tap() }
        let add = app.buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(app.buttons["Enter manually"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openServingSelector() -> XCUIElement {
        app.buttons["Saved"].firstMatch.tap()
        let serving = app.buttons["Serving of Test Chicken"].firstMatch
        XCTAssertTrue(serving.waitForExistence(timeout: 5))
        serving.tap()
        assertKeyboardOpens()
        return app.buttons["Done"].firstMatch
    }

    @MainActor
    private func swipeDown(fromY y: CGFloat, distance: CGFloat = 260, slant: CGFloat = 0, velocity: XCUIGestureVelocity = .default) {
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: window.frame.width / 2, dy: y))
        start.press(
            forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: slant, dy: distance)),
            withVelocity: velocity, thenHoldForDuration: 0
        )
    }

    @MainActor
    private func assertKeyboardOpens() {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "The keyboard should open")
        // Let the sheet finish moving up with it.
        Thread.sleep(forTimeInterval: 0.8)
    }

    @MainActor
    private func assertKeyboardCloses() {
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4), "The keyboard should close")
        Thread.sleep(forTimeInterval: 0.8)
    }
}
