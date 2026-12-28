import XCTest

/// Searches for common and restaurant foods, keeping a picture of each.
final class CommonFoodsUITests: XCTestCase {
    @MainActor
    func testSearch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += ["-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO"]
        app.launch()
        let deny = app.buttons["Don’t Allow"].firstMatch
        let add = app.buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 90))
        if deny.waitForExistence(timeout: 4) { deny.tap() }
        add.tap()

        search("chicken", in: app, shows: "Chicken breast, boneless skinless, cooked")
        XCTAssertFalse(app.staticTexts["Restaurants"].exists)
        picture("1 chicken")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Show '")).firstMatch.tap()
        picture("2 chicken, show more")

        search("boneless skinless chicken thighs", in: app, shows: "Chicken thigh, skinless, cooked")
        picture("3 chicken thighs")

        search("big mac", in: app, shows: "McDonald's Big Mac")
        picture("4 big mac")

        search("mcdonalds fries", in: app, shows: "McDonald's World Famous Fries, medium")
        app.buttons["Size of World Famous Fries"].firstMatch.tap()
        picture("5 fries sizes")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Large'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["McDonald's World Famous Fries, large"].firstMatch.waitForExistence(timeout: 5))
        picture("6 fries picked")
        app.buttons["McDonald's World Famous Fries, large"].firstMatch.tap()

        // The menu is offered once a space ends the name.
        search("chipotle ", in: app, shows: "Browse Chipotle menu")
        picture("7 chipotle")
        app.buttons["Browse Chipotle menu"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Chipotle Barbacoa Burrito"].firstMatch.waitForExistence(timeout: 5))
        picture("8 chipotle menu")

        search("200 g banana", in: app, shows: "Banana")
        picture("9 banana by weight")
    }

    @MainActor
    private func search(_ text: String, in app: XCUIApplication, shows result: String) {
        let clear = app.buttons["Clear"].firstMatch
        if clear.exists { clear.tap() }
        // Typing a brand with a space after it leaves its filter on.
        let filter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove ' AND label ENDSWITH ' filter'")).firstMatch
        if filter.exists { filter.tap() }
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
        XCTAssertTrue(app.buttons[result].firstMatch.waitForExistence(timeout: 20), result)
        // Out of the keyboard's way.
        app.swipeUp(velocity: .slow)
        app.swipeDown(velocity: .slow)
    }

    @MainActor
    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
