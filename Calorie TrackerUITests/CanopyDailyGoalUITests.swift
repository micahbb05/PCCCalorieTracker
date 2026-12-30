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

    private func setup(activity: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-bmrSourceRaw", "manual", "-manualBMRCalories", "1800"]
        app.launchEnvironment = ["FRESH_START": "1", "APP_UI": "canopy"]
        app.launchEnvironment["HEALTH_ACTIVITY"] = activity
        app.launch()
        tap("Continue", app)
        XCTAssertTrue(app.staticTexts["About you"].waitForExistence(timeout: 10))
        tap("Continue", app)
        XCTAssertTrue(app.staticTexts["What’s your goal?"].waitForExistence(timeout: 10))
        return app
    }

    func testSetupWithoutHealth() {
        let app = setup()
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
        tap("Yes, adjust it each day", app)
        picture("6-follows-no-health")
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

    func testGoalsPage() {
        let app = XCUIApplication()
        app.launchEnvironment = ["APP_UI": "canopy", "FRESH_START": "1"]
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
