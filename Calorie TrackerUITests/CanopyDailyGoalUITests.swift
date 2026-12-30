import XCTest

/// Picks a pace and a kind of goal, in setup and on Goals, keeping a picture of each step.
final class CanopyDailyGoalUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func button(_ start: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func tap(_ start: String, _ app: XCUIApplication, line: UInt = #line) {
        let found = button(start, app)
        XCTAssertTrue(found.waitForExistence(timeout: 10), start, line: line)
        found.tap()
    }

    /// `answer` is what happens in Apple's sheet: "allow" or "decline".
    private func setup(activity: String? = nil, answer: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-bmrSourceRaw", "manual", "-manualBMRCalories", "1800"]
        app.launchEnvironment = ["FRESH_START": "1", "APP_UI": "canopy"]
        app.launchEnvironment["HEALTH_ACTIVITY"] = activity
        app.launchEnvironment["HEALTH_ANSWER"] = answer
        app.launch()
        tap("Continue", app)
        XCTAssertTrue(app.staticTexts["About you"].waitForExistence(timeout: 10))
        tap("Continue", app)
        XCTAssertTrue(app.staticTexts["What’s your goal?"].waitForExistence(timeout: 10))
        return app
    }

    func testSetupWithoutHealth() {
        let app = setup(answer: "decline")
        picture("1-goal-pounds")
        XCTAssertTrue(button("464 cal daily deficit", app).exists)
        tap("464 cal", app)
        XCTAssertTrue(button("1 lb a week", app).waitForExistence(timeout: 5))
        picture("2-goal-calories")
        tap("Set my own calories", app)
        XCTAssertTrue(app.staticTexts["Set your own calories"].waitForExistence(timeout: 5))
        picture("3-own")
        tap("Help me choose instead", app)
        XCTAssertTrue(button("1 lb a week", app).waitForExistence(timeout: 5), "The pace was lost")
        tap("Maintain weight", app)
        picture("4-maintain")
        tap("Lose weight", app)
        tap("Continue", app)
        XCTAssertTrue(app.staticTexts["Should your goal follow your activity?"].waitForExistence(timeout: 10))
        XCTAssertTrue(button("No, keep it the same", app).isSelected)
        picture("5-same-no-health")
        for _ in 1...2 {
            tap("Yes, adjust it each day", app)
            XCTAssertTrue(message(in: app).waitForExistence(timeout: 5), "Nothing said why")
            XCTAssertTrue(button("No, keep it the same", app).isSelected, "It didn't go back")
            XCTAssertFalse(button("Yes, adjust it each day", app).isSelected)
        }
        picture("6-declined")
        tap("Continue", app)
        XCTAssertTrue(app.staticTexts["What matters to you?"].waitForExistence(timeout: 10))
    }

    private func message(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Turn on steps in the Health app'")).firstMatch
    }

    /// Details typed in by hand, then Health allowed by picking Yes.
    func testAllowingHealthLater() {
        let app = setup(activity: "210,260,640,240,480,280,720,190,300,610,220,510,260,700", answer: "allow")
        tap("Continue", app)
        XCTAssertTrue(button("No, keep it the same", app).waitForExistence(timeout: 10))
        XCTAssertTrue(button("No, keep it the same", app).isSelected)
        tap("Yes, adjust it each day", app)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Most days'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(button("Yes, adjust it each day", app).isSelected)
        XCTAssertFalse(message(in: app).exists)
        picture("6-allowed")
    }

    /// On Goals, declining keeps whichever goal there was. Calories you burn offers Health too.
    func testDecliningOnGoals() {
        let app = XCUIApplication()
        app.launchEnvironment = ["APP_UI": "canopy", "FRESH_START": "1", "HEALTH_ANSWER": "decline"]
        app.launchArguments = [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-goalTypeRaw", "fixed",
            "-caloriePlanningModeRaw", "calorieBased", "-bmrSourceRaw", "manual", "-manualBMRCalories", "1800",
        ]
        app.launch()
        tap("Goals", app)
        app.swipeUp()
        tap("Calories you burn", app)
        XCTAssertTrue(app.buttons["Connect Apple Health"].waitForExistence(timeout: 10))
        picture("19-burned-connect")
        app.buttons["Connect Apple Health"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Turn on steps'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Connect Apple Health"].exists)
        picture("20-burned-declined")
        tap("Done", app)
        app.swipeDown()
        tap("Daily goal", app)
        tap("Follows activity", app)
        sleep(2)
        XCTAssertTrue(message(in: app).exists)
        XCTAssertTrue(button("My own number", app).isSelected, "The goal before was lost")
        picture("21-goals-declined")
    }

    func testSetupWithHealth() {
        let app = setup(activity: "210,260,640,240,480,280,720,190,300,610,220,510,260,700")
        tap("Continue", app)
        XCTAssertTrue(button("Yes, adjust it each day", app).waitForExistence(timeout: 10))
        XCTAssertTrue(button("Yes, adjust it each day", app).isSelected)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Most days'")).firstMatch.waitForExistence(timeout: 5)
            || app.otherElements.matching(NSPredicate(format: "label BEGINSWITH 'Most days'")).firstMatch.exists)
        picture("7-follows-health")
        tap("No, keep it the same", app)
        picture("8-same-health")
    }

    @MainActor
    func testSmartAdjustment() {
        let app = CanopyInsightUITests().launch(extra: [
            "-caloriePlanningModeRaw", "weightGoal", "-manualBMRCalories", "1500",
            "-weightGoalStateData", "\"{\\\"weeklyChangePounds\\\":-1,\\\"activityLevel\\\":\\\"moderatelyActive\\\"}\"",
        ])
        tap("Goals", app)
        app.swipeUp()
        picture("14-goals-adjustment")
        tap("Smart adjustment", app)
        let toggle = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Smart adjustment'")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Mark unusual days"].exists || app.buttons["Mark unusual days"].exists)
        picture("15-adjustment-on")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '2,325'")).firstMatch.waitForExistence(timeout: 5), "Not at usual activity")
        picture("16-adjustment-off")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["Mark unusual days"].waitForExistence(timeout: 5))
        picture("17-adjustment-on-again")
        tap("Done", app)
        tap("Daily goal", app)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Usual activity'")).firstMatch.waitForExistence(timeout: 5))
        picture("18-daily-goal-learned")
    }

    /// Finished setup, but without body details, as after reinstalling.
    private func launchWithoutDetails(fresh: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["APP_UI": "canopy", "HEALTH_ANSWER": "decline", "ASKS_FOR_DETAILS": "1"]
        if fresh { app.launchEnvironment["FRESH_START"] = "1" }
        app.launchArguments = ["-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO"]
        app.launch()
        return app
    }

    private let missing = "Your food and settings are still here. Your calorie goal needs your age, sex, height, and weight."

    func testMissingDetails() {
        var app = launchWithoutDetails()
        XCTAssertTrue(app.staticTexts[missing].waitForExistence(timeout: 40), "Never asked")
        XCTAssertFalse(app.buttons["Skip"].exists)
        picture("22-missing")
        // Closing the app doesn't get past it.
        app.terminate()
        app = launchWithoutDetails(fresh: false)
        XCTAssertTrue(app.staticTexts[missing].waitForExistence(timeout: 40), "Closing the app got past it")
        tap("Enter details manually", app)
        XCTAssertTrue(app.staticTexts["About you"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Skip"].exists)
        tap("Continue", app)
        XCTAssertTrue(app.staticTexts["Add your age, sex, height, and weight to continue."].waitForExistence(timeout: 5))
        picture("23-missing-details")
        tap("I know my measured", app)
        tap("Continue", app)
        XCTAssertTrue(app.staticTexts["Add your measured calories to continue."].waitForExistence(timeout: 5), "Got past without a number")
        picture("24-missing-measured")
        tap("Use my body details", app)
        for (field, text) in [("Age", "35"), ("Height, feet", "5"), ("Height, inches", "10"), ("Weight", "180")] {
            // The row's name is read first, as in "Age, Age".
            let box = app.textFields.matching(NSPredicate(format: "label ENDSWITH %@", field)).firstMatch
            XCTAssertTrue(box.waitForExistence(timeout: 5), field)
            box.tap()
            box.typeText(text)
        }
        app.buttons["Male"].firstMatch.tap()
        picture("25-missing-filled")
        tap("Continue", app)
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))
        app.terminate()
        app = launchWithoutDetails(fresh: false)
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts[missing].waitForExistence(timeout: 12), "Asked again")
    }

    func testOwnCaloriesInsteadOfDetails() {
        let app = launchWithoutDetails()
        XCTAssertTrue(app.staticTexts[missing].waitForExistence(timeout: 40), "Never asked")
        tap("Set my own calories", app)
        XCTAssertTrue(app.staticTexts["Set your own calories"].waitForExistence(timeout: 10))
        picture("26-missing-own")
        tap("Continue", app)
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))
        tap("Goals", app)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'My own number' OR value CONTAINS 'My own number'")).firstMatch.waitForExistence(timeout: 5))
        picture("27-missing-own-goals")
    }

    private func fillInDetails(_ app: XCUIApplication) {
        for (field, text) in [("Age", "35"), ("Height, feet", "5"), ("Height, inches", "10"), ("Weight", "180")] {
            let box = app.textFields.matching(NSPredicate(format: "label ENDSWITH %@", field)).firstMatch
            XCTAssertTrue(box.waitForExistence(timeout: 5), field)
            box.tap()
            box.typeText(text)
        }
        app.buttons["Male"].firstMatch.tap()
    }

    private func see(_ title: String, _ app: XCUIApplication, closes: Bool = false, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), title, line: line)
        sleep(1)
        XCTAssertFalse(app.buttons["Skip"].exists, "Skip on \(title)", line: line)
        XCTAssertEqual(app.buttons["Close setup"].exists, closes, "Close on \(title)", line: line)
    }

    private func redoSetup(_ app: XCUIApplication) {
        app.tabBars.buttons["Goals"].tap()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Settings"].firstMatch.tap()
        let about = button("About & setup", app)
        for _ in 0..<4 where !about.waitForExistence(timeout: 2) || !about.isHittable { app.swipeUp() }
        about.tap()
        tap("Go through setup again", app)
    }

    /// Someone whose phone already shares steps changes to Follows activity.
    func testFollowingActivityWhenAlreadyShared() {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "APP_UI": "canopy", "FRESH_START": "1", "HEALTH_ACTIVITY": "210,260,640,240,480,280,720,190,300,610,220,510,260,700",
        ]
        app.launchArguments = [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO",
            "-bmrSourceRaw", "manual", "-manualBMRCalories", "1800",
        ]
        app.launch()
        tap("Goals", app)
        tap("Daily goal", app)
        tap("My own number", app)
        XCTAssertTrue(button("My own number", app).isSelected)
        tap("Follows activity", app)
        sleep(2)
        XCTAssertTrue(button("Follows activity", app).isSelected)
        XCTAssertFalse(message(in: app).exists)
        picture("28-already-shared")
    }

    /// From the nutrients page to the end.
    private func finishSetup(_ app: XCUIApplication) {
        for (title, next) in [("What matters to you?", "Continue"), ("Pick your color", "Continue"),
                              ("Do you eat at PCC?", "Not now"), ("Share the foods you add?", "Don’t share")] {
            see(title, app)
            tap(next, app)
        }
        see("You’re all set.", app)
    }

    private func suggestedGoals(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["APP_UI": "canopy", "FRESH_START": "1", "HEALTH_ANSWER": "decline"]
        app.launchArguments = [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-caloriePlanningModeRaw", "weightGoal",
            "-bmrSourceRaw", "bodyDetails", "-manualProfileAge", "35", "-manualProfileSexRaw", "male",
            "-manualProfileHeightFeet", "5", "-manualProfileHeightInches", "10", "-manualProfileWeightPounds", "180",
        ] + extra
        app.launch()
        tap("Goals", app)
        sleep(1)
        app.swipeUp()
        return app
    }

    /// Nothing changes until the suggestions are accepted, and then they are no longer offered.
    func testSuggestedGoals() {
        var app = suggestedGoals()
        let protein = NSPredicate(format: "label CONTAINS 'Protein' AND (label CONTAINS '150' OR value CONTAINS '150')")
        XCTAssertTrue(app.buttons.matching(protein).firstMatch.waitForExistence(timeout: 10))
        picture("34-suggested-button")
        tap("Suggested goals", app)
        XCTAssertTrue(app.buttons["Use these"].waitForExistence(timeout: 5))
        let change = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Protein, from 150 to '")).firstMatch
        XCTAssertTrue(change.exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Protein will still follow'")).firstMatch.exists)
        let new = change.label.components(separatedBy: " to ")[1].components(separatedBy: " ")[0]
        picture("35-suggested-sheet")
        app.buttons["Cancel"].firstMatch.tap()
        sleep(1)
        XCTAssertTrue(app.buttons.matching(protein).firstMatch.exists, "Cancel changed the goal")
        tap("Suggested goals", app)
        tap("Use these", app)
        sleep(2)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Protein' AND (label CONTAINS %@ OR value CONTAINS %@)", new, new)).firstMatch.exists, "Protein isn't \(new)")
        XCTAssertFalse(app.buttons["Suggested goals"].exists, "Still offered")
        picture("36-suggested-used")
        app.terminate()

        app = suggestedGoals(extra: ["-proteinPerPoundThousandths", "1200"])
        tap("Suggested goals", app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Protein will still follow your weight, at 0'")).firstMatch.waitForExistence(timeout: 5))
        picture("37-suggested-per-pound")
    }

    /// A whole first setup typed by hand, then setup again from Settings: it can be closed, and the measured number starts empty.
    func testRedoingSetup() {
        let welcome = "Choose a daily calorie target or let it adjust with your activity."
        let app = XCUIApplication()
        app.launchEnvironment = ["APP_UI": "canopy", "FRESH_START": "1", "HEALTH_ANSWER": "decline"]
        app.launch()
        see(welcome, app)
        tap("Enter details manually", app)
        see("About you", app)
        fillInDetails(app)
        tap("Continue", app)
        see("What’s your goal?", app)
        tap("Continue", app)
        see("Should your goal follow your activity?", app)
        tap("Continue", app)
        finishSetup(app)
        tap("Start tracking", app)
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))

        redoSetup(app)
        see(welcome, app, closes: true)
        picture("29-redo-welcome")
        tap("Continue", app)
        see("About you", app)
        picture("30-redo-details")
        tap("I know my measured", app)
        sleep(1)
        picture("31-redo-measured-empty")
        tap("Continue", app)
        XCTAssertTrue(app.staticTexts["Add your measured calories to continue."].waitForExistence(timeout: 5), "It wasn't empty")
        let box = app.textFields.firstMatch
        box.tap()
        box.typeText("1650")
        picture("32-redo-measured-typed")
        tap("Continue", app)
        see("What’s your goal?", app)
        tap("Continue", app)
        see("Should your goal follow your activity?", app)
        tap("Continue", app)
        finishSetup(app)
        tap("Start tracking", app)
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))

        // Someone's own number is still offered back.
        redoSetup(app)
        see(welcome, app, closes: true)
        tap("Continue", app)
        see("About you", app)
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "1650")
        picture("33-redo-measured-kept")
        // Back to the first page, which is where it can be closed.
        app.navigationBars.buttons.firstMatch.tap()
        see(welcome, app, closes: true)
        app.buttons["Close setup"].tap()
        XCTAssertTrue(app.tabBars.buttons["Progress"].waitForExistence(timeout: 10))
    }

    func testGoalsPage() {
        let app = XCUIApplication()
        app.launchEnvironment = ["APP_UI": "canopy", "FRESH_START": "1", "HEALTH_ANSWER": "allow"]
        app.launchArguments = [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-goalTypeRaw", "deficit",
            "-bmrSourceRaw", "manual", "-manualBMRCalories", "1800",
        ]
        app.launch()
        tap("Goals", app)
        picture("9-goals")
        tap("Daily goal", app)
        for (index, choice) in ["Same every day", "Follows activity", "My own number"].enumerated() {
            tap(choice, app)
            sleep(1)
            XCTAssertTrue(button(choice, app).isSelected, choice)
            picture("10-popup-\(index)")
        }
        tap("Same every day", app)
        tap("Done", app)
        XCTAssertTrue(button("Maintain", app).isSelected, "Maintaining was lost")
        tap("Lose", app)
        picture("11-goals-same")
        tap("464 cal", app)
        picture("12-goals-calories")
        tap("Daily goal", app)
        tap("Follows activity", app)
        tap("Done", app)
        XCTAssertTrue(button("1 lb a week", app).waitForExistence(timeout: 5), "The pace was lost")
        picture("13-goals-follows")
    }
}
