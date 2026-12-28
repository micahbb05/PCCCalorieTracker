import XCTest

/// Corrects a saved food that a recipe uses, and takes back a changed amount, keeping a picture of each step.
final class CanopyPickedUITests: XCTestCase {
    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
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
            ["id": UUID().uuidString, "name": name, "servingAmount": 1, "servingUnit": "serving", "createdAt": 780_000_000,
             "lastUsedAt": 780_000_000, "ingredients": ingredients]
        }
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-caloriePlanningModeRaw", "calorieBased", "-goalTypeRaw", "deficit", "-deficitCalories", "400",
            "-manualBMRCalories", "2150", "-nutrientGoalsData", quoted(["g_protein": 150]),
            "-dailyEntryArchiveData", quoted([today: [[
                "id": UUID().uuidString, "name": "Jasmine Rice", "calories": 195, "nutrientValues": ["g_protein": 4],
                "servingAmount": 150, "servingUnit": "g", "createdAt": Date().addingTimeInterval(-60).timeIntervalSinceReferenceDate, "mealGroup": "lunch",
            ]]]),
            "-quickAddFoodsData", quoted([[
                "id": yogurt, "name": "Greek Yogurt", "calories": 150, "nutrientValues": ["g_protein": 20], "servingAmount": 1,
                "servingUnit": "cup", "createdAt": 780_000_000, "lastUsedAt": 780_000_000,
            ]]),
            "-recipesData", quoted([
                recipe("Overnight Oats", [ingredient("Greek Yogurt", 150, source: yogurt), ingredient("Oats", 270)]),
                recipe("Berry Smoothie", [ingredient("Greek Yogurt", 150, source: yogurt, times: 0.5), ingredient("Berries", 145)]),
                recipe("Toast", [ingredient("Bread", 160)]),
            ]),
        ] + extra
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

    /// Corrects the yogurt from 150 to 120 calories, then opens a recipe that uses it.
    @MainActor
    private func correctFood(undo: Bool, shows calories: String) {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Add"].firstMatch)
        tap(app.buttons["Saved"].firstMatch)
        let food = app.buttons["Greek Yogurt"].firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 10))
        food.press(forDuration: 1.2)
        tap(app.buttons["Edit saved food"].firstMatch)
        let field = app.textFields["Calories"].firstMatch
        tap(field)
        field.typeText("120")
        tap(app.buttons["Save food"].firstMatch)
        XCTAssertTrue(app.navigationBars["2 recipes use this food"].waitForExistence(timeout: 10))
        if !undo { picture("fix-sheet") }
        tap(app.buttons["Update 2 recipes"].firstMatch)
        if undo { tap(app.buttons["Undo"].firstMatch) } else { picture("fix-toast") }
        tap(app.buttons["Recipes"].firstMatch)
        tap(app.buttons["Overnight Oats"].firstMatch)
        let total = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", calories)).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 10))
        picture("fix-recipe-\(calories)")
    }

    @MainActor
    func testCorrectedFoodUpdatesRecipes() { correctFood(undo: false, shows: "390") }

    @MainActor
    func testRecipeUpdateCanBeUndone() { correctFood(undo: true, shows: "420") }

    /// The weight is 178 lb from body details, or the trend when this simulator has weigh-ins in Health.
    @MainActor
    func testProteinFollowsWeight() {
        continueAfterFailure = false
        let app = launch([
            "-bmrSourceRaw", "bodyDetails", "-manualProfileAge", "30", "-manualProfileHeightFeet", "5",
            "-manualProfileHeightInches", "10", "-manualProfileWeightPounds", "178", "-healthWeighInsData", "[]",
        ])
        tap(app.buttons["Goals"].firstMatch)
        let protein = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Protein'")).firstMatch
        var shown: String { "\(protein.label), \(protein.value as? String ?? "")" }
        for _ in 0..<4 where !protein.isHittable { app.swipeUp() }
        tap(protein)
        tap(app.buttons["Per pound"].firstMatch)
        // Turning it on keeps the goal.
        XCTAssertTrue(app.staticTexts["150 g a day"].firstMatch.waitForExistence(timeout: 5))
        picture("Per pound")
        tap(app.buttons["More, Grams per pound"].firstMatch)
        let raised = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' g a day' AND label != '150 g a day'")).firstMatch
        XCTAssertTrue(raised.waitForExistence(timeout: 5))
        let goal = raised.label.replacingOccurrences(of: " a day", with: "")
        picture("More per pound")
        tap(app.buttons["Done"].firstMatch)
        picture("Goals")
        XCTAssertTrue(shown.contains("0.85 g per pound"), shown)
        XCTAssertTrue(shown.contains(goal), shown)
        // Fixed keeps the grams it had reached.
        tap(protein)
        tap(app.buttons["Fixed"].firstMatch)
        picture("Per pound off")
        tap(app.buttons["Done"].firstMatch)
        XCTAssertTrue(protein.waitForExistence(timeout: 5))
        XCTAssertFalse(shown.contains("per pound"), shown)
        XCTAssertTrue(shown.contains(goal), shown)
    }

    @MainActor
    func testChangedAmountCanBeUndone() {
        continueAfterFailure = false
        let app = launch()
        let amount = app.buttons.matching(NSPredicate(format: "label == 'Serving of Jasmine Rice' AND value CONTAINS '150 g'")).firstMatch
        tap(amount)
        app.typeText("15")
        picture("amount")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Done' OR label BEGINSWITH 'Set' OR label BEGINSWITH 'Save'")).firstMatch)
        // It only stays for 3 seconds, so there is no time to check or picture it first.
        tap(app.buttons["Undo"].firstMatch)
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        picture("undone")
    }
}
