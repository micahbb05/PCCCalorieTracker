import XCTest

/// Walks through Canopy on an iPad, upright and on its side, keeping a picture of each page and sheet.
/// Skipped on an iPhone.
final class CanopyPadUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Only for iPad")
    }

    override func tearDown() {
        MainActor.assumeIsolated { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func tap(_ button: XCUIElement, in app: XCUIApplication, scrolls: Bool = false, _ line: UInt = #line) {
        var tries = 0
        while scrolls, !(button.exists && button.isHittable), tries < 8 { app.swipeUp(velocity: .slow); tries += 1 }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(button)", line: line)
        if button.exists { button.tap() }
    }

    private func starting(_ text: String) -> NSPredicate { NSPredicate(format: "label BEGINSWITH %@", text) }

    @MainActor
    private func pages(_ way: String, orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let nutrients = "\"[\\\"g_protein\\\",\\\"g_carbs\\\",\\\"g_fat\\\",\\\"g_fiber\\\",\\\"mg_sodium\\\"]\""
        let app = CanopyInsightUITests().launch(extra: ["-trackedNutrientsData", nutrients])
        XCTAssertTrue(app.buttons["Previous day"].firstMatch.waitForExistence(timeout: 20))
        picture("\(way)-today")
        tap(app.buttons["Previous day"].firstMatch, in: app)
        picture("\(way)-yesterday")
        app.swipeUp()
        picture("\(way)-yesterday-down")
        tap(app.buttons["Progress"].firstMatch, in: app)
        picture("\(way)-progress")
        app.swipeUp()
        picture("\(way)-progress-down")
        app.swipeUp()
        picture("\(way)-progress-end")
        tap(app.buttons["Goals"].firstMatch, in: app)
        picture("\(way)-goals")
        app.swipeUp()
        picture("\(way)-goals-down")
        tap(app.buttons["Add"].firstMatch, in: app)
        picture("\(way)-add")
        tap(app.buttons["Grilled Chicken Breast"].firstMatch, in: app)
        picture("\(way)-add-picked")
        tap(app.buttons["1 food picked"].firstMatch, in: app)
        picture("\(way)-add-list")
    }

    @MainActor
    private func sheets(_ way: String, orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let app = CanopyInsightUITests().launch()
        tap(app.buttons.matching(starting("Eggs")).firstMatch, in: app)
        picture("\(way)-sheet-amount")
        tap(app.buttons["Done"].firstMatch, in: app)
        tap(app.buttons["Goals"].firstMatch, in: app)
        tap(app.buttons.matching(starting("Daily goal")).firstMatch, in: app)
        picture("\(way)-sheet-basis")
        tap(app.buttons["Done"].firstMatch, in: app)
        tap(app.buttons["Add"].firstMatch, in: app)
        tap(app.buttons["Recipes"].firstMatch, in: app)
        picture("\(way)-recipes")
        tap(app.buttons["Rice Bowl"].firstMatch, in: app)
        picture("\(way)-sheet-recipe")
    }

    @MainActor
    private func more(_ way: String, orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let nutrients = "\"[\\\"g_protein\\\",\\\"g_carbs\\\",\\\"g_fat\\\"]\""
        let app = CanopyInsightUITests().launch(extra: ["-trackedNutrientsData", nutrients])
        tap(app.buttons["Previous day"].firstMatch, in: app)
        tap(app.buttons["Previous day"].firstMatch, in: app)
        picture("\(way)-more-older")
        tap(app.buttons["Goals"].firstMatch, in: app)
        tap(app.buttons["Settings"].firstMatch, in: app)
        picture("\(way)-more-settings")
        tap(app.buttons["Done"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Add"].firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["Add"].firstMatch, in: app)
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("chicken")
        picture("\(way)-more-search")
        tap(app.buttons["Grilled Chicken Breast"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["1 food picked"].waitForExistence(timeout: 5))
        // Turning the iPad keeps what was picked.
        XCUIDevice.shared.orientation = orientation == .portrait ? .landscapeLeft : .portrait
        XCTAssertTrue(app.buttons["1 food picked"].waitForExistence(timeout: 5))
        picture("\(way)-more-turned")
        tap(app.buttons.matching(starting("Log 280")).firstMatch, in: app)
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 5))
        picture("\(way)-more-logged")
    }

    @MainActor func testMoreUpright() { more("tall", orientation: .portrait) }
    @MainActor func testMoreOnTheSide() { more("wide", orientation: .landscapeLeft) }
    @MainActor func testPagesUpright() { pages("tall", orientation: .portrait) }
    @MainActor func testPagesOnTheSide() { pages("wide", orientation: .landscapeLeft) }
    @MainActor func testSheetsUpright() { sheets("tall", orientation: .portrait) }
    @MainActor func testSheetsOnTheSide() { sheets("wide", orientation: .landscapeLeft) }
}
