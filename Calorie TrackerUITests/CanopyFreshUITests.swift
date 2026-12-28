import XCTest

/// Fills in a missing nutrient, logs a food again, saves up for a day, picks goal days, and corrects an ingredient,
/// keeping a picture of each step.
final class CanopyFreshUITests: XCTestCase {
    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let today = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        let yogurt = UUID().uuidString
        func ingredient(_ name: String, _ calories: Int, source: String? = nil, times: Double = 1) -> [String: Any] {
            var item: [String: Any] = [
                "id": UUID().uuidString, "name": name, "baseCalories": calories, "baseNutrients": ["g_protein": 20],
                "baseServingAmount": 1, "servingUnit": "cup", "logMultiplier": times,
            ]
            item["sourceQuickAddID"] = source
            return item
        }
        func recipe(_ name: String, _ ingredients: [[String: Any]]) -> [String: Any] {
            ["id": UUID().uuidString, "name": name, "servingAmount": 4, "servingUnit": "serving", "createdAt": 780_000_000,
             "lastUsedAt": 780_000_000, "ingredients": ingredients]
        }
        func food(_ name: String, _ calories: Int, _ nutrients: [String: Int], _ amount: Double, _ unit: String) -> [String: Any] {
            ["id": UUID().uuidString, "name": name, "calories": calories, "nutrientValues": nutrients, "servingAmount": amount,
             "servingUnit": unit, "createdAt": Date().addingTimeInterval(-60).timeIntervalSinceReferenceDate, "mealGroup": "lunch"]
        }
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-caloriePlanningModeRaw", "calorieBased", "-goalTypeRaw", "deficit", "-deficitCalories", "400",
            "-manualBMRCalories", "2150", "-nutrientGoalsData", quoted(["g_protein": 150, "mg_sodium": 2300]),
            "-trackedNutrientsData", quoted(["g_protein", "mg_sodium"]),
            "-dailyEntryArchiveData", quoted([today: [
                food("Jasmine Rice", 195, ["g_protein": 4], 150, "g"), food("Tomato Soup", 180, ["g_protein": 4, "mg_sodium": 890], 1, "cup"),
            ]]),
            "-quickAddFoodsData", quoted([[
                "id": yogurt, "name": "Greek Yogurt", "calories": 150, "nutrientValues": ["g_protein": 20], "servingAmount": 1,
                "servingUnit": "cup", "createdAt": 780_000_000, "lastUsedAt": 780_000_000,
            ]]),
            "-recipesData", quoted([
                recipe("Overnight Oats", [ingredient("Greek Yogurt", 150, source: yogurt), ingredient("Oats", 270)]),
                recipe("Berry Smoothie", [ingredient("Greek Yogurt", 150, source: yogurt, times: 0.5), ingredient("Berries", 145)]),
                recipe("Toast", [ingredient("Bread", 160)]),
            ]),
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
    private func tap(_ button: XCUIElement, _ line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(button)", line: line)
        button.tap()
    }

    @MainActor
    private func find(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    @MainActor
    func testMissingNutrientCanBeAdded() {
        continueAfterFailure = false
        let app = launch()
        picture("fresh-today")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sodium'")).firstMatch)
        tap(app.buttons["Add sodium to Jasmine Rice"].firstMatch)
        XCTAssertTrue(app.buttons["Estimate with AI"].exists)
        let field = app.textFields["Sodium in Jasmine Rice"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("10")
        picture("fresh-missing-typing")
        tap(app.buttons["Save"].firstMatch)
        XCTAssertTrue(find("900 of", in: app).waitForExistence(timeout: 5))
        picture("fresh-missing-added")
    }

    @MainActor
    func testFoodCanBeLoggedAgain() {
        continueAfterFailure = false
        let app = launch()
        let rice = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Jasmine Rice'")).firstMatch
        XCTAssertTrue(rice.waitForExistence(timeout: 10))
        if !rice.isHittable { app.swipeUp() }
        rice.press(forDuration: 1.2)
        picture("fresh-again-menu")
        tap(app.buttons["Log again"].firstMatch)
        let log = app.buttons["Log 195 cal to today's lunch"].firstMatch
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        picture("fresh-again-sheet")
        log.tap()
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 5))
        picture("fresh-again-done")
    }

    @MainActor
    func testGoalsCanBeSavedUpAndSetByDay() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Goals"].firstMatch)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save up'")).firstMatch
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        picture("fresh-goals")
        tap(row)
        picture("fresh-save-up")
        // The one picked to start with is the last. Turned off, there is nothing to save up for.
        let choices = (1...7).map { offset in
            app.buttons[Calendar.current.date(byAdding: .day, value: offset, to: Date())!.formatted(.dateTime.weekday(.wide))].firstMatch
        }
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save up' AND label CONTAINS ' for '")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        choices[6].tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        picture("save-up-none")
        choices[1].tap()
        choices[2].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        picture("save-up-two")
        save.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'for 2 days'")).firstMatch.waitForExistence(timeout: 5))
        picture("save-up-saved")
        // Stopped, so the next run starts without a plan.
        tap(row)
        tap(app.buttons["Stop saving up"].firstMatch)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save up' AND label CONTAINS 'Off'")).firstMatch.waitForExistence(timeout: 5))
        // "Weekends" when an earlier run left it on.
        let days = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Some days' OR label BEGINSWITH 'Weekends'")).firstMatch
        tap(days)
        let toggle = app.switches.firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        picture("fresh-some-days")
    }

    @MainActor
    func testIngredientNumberCanBeCorrected() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Add"].firstMatch)
        tap(app.buttons["Recipes"].firstMatch)
        let oats = app.buttons["Overnight Oats"].firstMatch
        XCTAssertTrue(oats.waitForExistence(timeout: 10))
        oats.press(forDuration: 1.2)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit'")).firstMatch)
        XCTAssertTrue(app.staticTexts["calories per serving"].firstMatch.waitForExistence(timeout: 10))
        picture("fresh-recipe")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Oats'")).firstMatch)
        let field = app.textFields["Calories"].firstMatch
        tap(field)
        field.typeText("350")
        picture("fresh-ingredient")
        tap(app.buttons["Save"].firstMatch)
        // 150 of yogurt and 350 of oats, in 4 servings.
        XCTAssertTrue(app.staticTexts["125"].firstMatch.waitForExistence(timeout: 5))
        picture("fresh-recipe-corrected")
    }

    /// A saved food keeps its unit while it's logged, but as an ingredient it can be in any.
    @MainActor
    func testUnitChangesForIngredientsNotSavedFoods() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Add"].firstMatch)
        tap(app.buttons["Saved"].firstMatch)
        tap(app.buttons["Serving of Greek Yogurt"].firstMatch)
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Change unit"].exists)
        picture("unit-saved-food")
        tap(app.buttons["Done"].firstMatch)
        tap(app.buttons["Recipes"].firstMatch)
        tap(app.buttons["Overnight Oats"].firstMatch)
        tap(app.buttons["Serving of Oats"].firstMatch)
        XCTAssertTrue(app.buttons["Change unit"].firstMatch.waitForExistence(timeout: 5))
        picture("unit-ingredient")
    }
}
