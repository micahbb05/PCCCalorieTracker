import XCTest

/// Goes through What's new and setup, page by page.
final class CanopyWhatsNewUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    private func see(_ title: String, _ app: XCUIApplication, _ name: String) {
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), title)
        sleep(1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(hasIconAlert(app), "The icon changed before the end, on \(title)")
    }

    private func hasIconAlert(_ app: XCUIApplication) -> Bool { app.alerts.firstMatch.exists || springboard.alerts.firstMatch.exists }

    /// Picks a theme that isn't in use, so the icon has to change.
    private func pickAnotherTheme(_ app: XCUIApplication) {
        let evergreen = app.buttons["Evergreen"]
        (evergreen.isSelected ? app.buttons["Lagoon"] : evergreen).tap()
    }

    private func expectIconAlertAtTheEnd(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))
        for _ in 0..<10 where !hasIconAlert(app) { sleep(1) }
        XCTAssertTrue(hasIconAlert(app), "The icon didn't change at the end")
        for alert in [springboard.alerts.firstMatch, app.alerts.firstMatch] where alert.exists { alert.buttons.firstMatch.tap() }
    }

    /// As right after installing, whatever other tests left behind.
    private func launchFresh(_ app: XCUIApplication) {
        app.launchEnvironment["FRESH_START"] = "1"
        app.launch()
        app.launchEnvironment["FRESH_START"] = nil
    }

    func testWhatsNew() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedOnboarding", "YES"]
        launchFresh(app)
        see("Welcome to version 2.0. Your food, recipes and goals are all still here.", app, "new-1-welcome")
        app.buttons["Continue"].tap()
        see("Pick your color", app, "new-2-color")
        pickAnotherTheme(app)
        see("Pick your color", app, "new-2-color-picked")
        app.buttons["Continue"].tap()
        see("Room for big days", app, "new-3-big-days")
        app.buttons["Continue"].tap()
        see("Quicker to add food", app, "new-4-food")
        app.buttons["Continue"].tap()
        see("Do you eat at PCC?", app, "new-5-menu")
        app.buttons["Not now"].tap()
        see("Share the foods you add?", app, "new-6-sharing")
        app.buttons["Don’t share"].tap()
        expectIconAlertAtTheEnd(app)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10), "It showed twice")
    }

    func testSetup() {
        let app = XCUIApplication()
        app.launchArguments = ["-bmrSourceRaw", "manual", "-manualBMRCalories", "1700"]
        launchFresh(app)
        see("Choose a daily calorie target or let it adjust with your activity.", app, "setup-1-welcome")
        app.buttons["Continue"].tap()
        see("About you", app, "setup-2-details")
        app.buttons["Continue"].tap()
        see("What’s your goal?", app, "setup-3-goal")
        app.buttons["Continue"].tap()
        see("Should your goal follow your activity?", app, "setup-3-activity")
        app.buttons["Continue"].tap()
        see("What matters to you?", app, "setup-4-nutrients")
        app.buttons["Continue"].tap()
        see("Pick your color", app, "setup-5-color")
        pickAnotherTheme(app)
        app.buttons["Continue"].tap()
        see("Do you eat at PCC?", app, "setup-6-menu")
        app.buttons["Turn on the menu"].tap()
        see("Share the foods you add?", app, "setup-7-sharing")
        app.buttons["Don’t share"].tap()
        see("You’re all set.", app, "setup-8-review")
        app.buttons["Start tracking"].tap()
        expectIconAlertAtTheEnd(app)

        // Someone new has nothing to catch up on.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))
    }

    /// Goals on the nutrients page fit the person, can be changed there, and are the ones saved.
    func testSuggestedGoals() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-bmrSourceRaw", "bodyDetails", "-manualProfileAge", "35", "-manualProfileSexRaw", "male",
            "-manualProfileHeightFeet", "5", "-manualProfileHeightInches", "10", "-manualProfileWeightPounds", "180",
            "-caloriePlanningModeRaw", "weightGoal", "-whatsNewSeen", "2.0", "-canopyTheme", "blue",
        ]
        launchFresh(app)
        for title in ["About you", "What’s your goal?", "Should your goal follow your activity?", "What matters to you?"] {
            XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 10))
            if title == "Should your goal follow your activity?" { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lose weight'")).firstMatch.tap() }
            app.buttons["Continue"].tap()
            see(title, app, "goals-\(title)")
        }
        let protein = app.buttons["Protein goal"]
        XCTAssertEqual(protein.value as? String, "130 g a day")
        XCTAssertFalse(app.buttons["Carbs goal"].exists)
        for name in ["Carbs", "Fat", "Fiber"] { app.buttons[name].firstMatch.tap() }
        XCTAssertTrue(app.buttons["Carbs goal"].exists)
        see("What matters to you?", app, "goals-checked")

        protein.tap()
        see("Protein goal", app, "goals-sheet")
        app.buttons["More, Protein"].tap()
        see("Protein goal", app, "goals-sheet-changed")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["What matters to you?"].waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertEqual(protein.value as? String, "135 g a day")
        let carbs = app.buttons["Carbs goal"].value as? String
        XCTAssertNotNil(carbs)
        for (title, next) in [("What matters to you?", "Continue"), ("Pick your color", "Continue"),
                              ("Do you eat at PCC?", "Not now"), ("Share the foods you add?", "Don’t share")] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), title)
            sleep(1)
            app.buttons[next].tap()
        }
        see("You’re all set.", app, "goals-review")
        app.buttons["Start tracking"].tap()
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))
        app.buttons["Goals"].firstMatch.tap()
        sleep(2)
        app.swipeUp()
        sleep(1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "goals-saved"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Protein' AND (label CONTAINS '135' OR value CONTAINS '135')")).firstMatch.exists)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Protein'")).firstMatch.tap()
        see("Protein goal", app, "goals-page-sheet")
        app.buttons["Done"].firstMatch.tap()

        // Redoing setup with another plan keeps the goals already there.
        app.buttons["Settings"].firstMatch.tap()
        let about = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'About & setup'")).firstMatch
        for _ in 0..<4 where !about.waitForExistence(timeout: 2) || !about.isHittable { app.swipeUp() }
        about.tap()
        XCTAssertTrue(app.buttons["Go through setup again"].waitForExistence(timeout: 10))
        app.buttons["Go through setup again"].tap()
        for title in ["About you", "What’s your goal?", "Should your goal follow your activity?", "What matters to you?"] {
            XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 10))
            if title == "Should your goal follow your activity?" { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gain weight'")).firstMatch.tap() }
            app.buttons["Continue"].tap()
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), title)
            sleep(1)
        }
        see("What matters to you?", app, "goals-again")
        XCTAssertEqual(app.buttons["Protein goal"].value as? String, "135 g a day")
        XCTAssertEqual(app.buttons["Carbs goal"].value as? String, carbs)
    }

    /// Setup has no Skip. Opened again from Settings it can be closed from the first page, even after leaving the app.
    func testClosingSetup() {
        let welcome = "Choose a daily calorie target or let it adjust with your activity."
        let app = XCUIApplication()
        app.launchArguments = ["-bmrSourceRaw", "manual", "-manualBMRCalories", "1700", "-canopyTheme", "blue"]
        launchFresh(app)
        let pages: [(String, String)] = [
            (welcome, "Continue"), ("About you", "Continue"), ("What’s your goal?", "Continue"),
            ("Should your goal follow your activity?", "Continue"), ("What matters to you?", "Continue"),
            ("Pick your color", "Continue"), ("Do you eat at PCC?", "Not now"), ("Share the foods you add?", "Don’t share"),
            ("You’re all set.", "Start tracking"),
        ]
        for (index, page) in pages.enumerated() {
            see(page.0, app, "close-\(index)")
            XCTAssertFalse(app.buttons["Skip"].exists, "Skip on \(page.0)")
            XCTAssertFalse(app.buttons["Close setup"].exists, "Someone new could close \(page.0)")
            app.buttons[page.1].tap()
        }
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))

        app.buttons["Goals"].firstMatch.tap()
        app.buttons["Settings"].firstMatch.tap()
        let about = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'About & setup'")).firstMatch
        for _ in 0..<4 where !about.waitForExistence(timeout: 2) || !about.isHittable { app.swipeUp() }
        about.tap()
        let again = app.buttons["Go through setup again"]
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        again.tap()
        see(welcome, app, "close-again")
        app.buttons["Continue"].tap()
        see("About you", app, "close-again-details")
        XCTAssertFalse(app.buttons["Skip"].exists)
        app.terminate()
        app.launch()
        see(welcome, app, "close-reopened")
        XCTAssertTrue(app.buttons["Close setup"].exists, "There was no way out")
        app.buttons["Close setup"].tap()
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10), "Setup came back")
    }
}
