import XCTest

/// Sets a recipe's calories from the number on top, and changes an ingredient with the total following.
final class CanopyRecipeCaloriesUITests: XCTestCase {
    @MainActor
    func testSettingCaloriesAndIngredients() {
        continueAfterFailure = false
        let foods: [(String, Int, Int, Double, String)] = [
            ("Chicken Thighs", 301, 41, 170, "g"), ("Jasmine Rice", 274, 5, 75, "g"), ("Broccoli", 41, 3, 120, "g"),
            ("Soy Sauce", 8, 1, 15, "ml"), ("Sesame Oil", 40, 0, 5, "ml"),
        ]
        let recipe: [String: Any] = [
            "id": UUID().uuidString, "name": "Chicken Rice Bowl", "servingAmount": 1, "servingUnit": "serving", "createdAt": 780_000_000, "lastUsedAt": 780_000_000,
            "ingredients": foods.map { food -> [String: Any] in
                ["id": UUID().uuidString, "name": food.0, "baseCalories": food.1, "baseNutrients": ["g_protein": food.2],
                 "baseServingAmount": food.3, "servingUnit": food.4, "logMultiplier": 1]
            },
        ]
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: [recipe]), as: UTF8.self)
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += ["-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-recipesData", "\"" + json.replacingOccurrences(of: "\"", with: "\\\"") + "\""]
        app.launch()
        let deny = app.buttons["Don’t Allow"].firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }
        for label in ["Add", "Recipes", "Chicken Rice Bowl", "664 calories"] {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15), label)
            button.tap()
        }

        // Opens on the calories, with the number ready to type over.
        let field = app.textFields["Amount"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "664")
        Thread.sleep(forTimeInterval: 0.8)
        keep("1-opened")
        field.typeText("600")
        // Whole grams come to a little under or over.
        XCTAssertTrue(total(598...603, in: app).waitForExistence(timeout: 3), "The total should follow before Done")
        keep("2-typing")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(amount("Chicken Thighs", app), "154 g")
        XCTAssertEqual(amount("Jasmine Rice", app), "68 g")
        XCTAssertEqual(amount("Broccoli", app), "108 g")
        Thread.sleep(forTimeInterval: 0.6)
        keep("3-set")
        // The switch would be below the ingredients, off the screen.
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Meal"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.switches["Save changes to recipe"].exists, "Rounding isn't a change to the recipe")
        app.swipeDown()

        // An ingredient's amount moves the total while its sheet is still open.
        app.buttons["Serving of Chicken Thighs"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        field.typeText("200")
        XCTAssertTrue(total(679...684, in: app).waitForExistence(timeout: 3), "The total should follow the ingredient")
        keep("4-ingredient")
        // And so do its calories.
        app.buttons["354 cal"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.8)
        field.typeText("177")
        XCTAssertTrue(total(502...507, in: app).waitForExistence(timeout: 3), "The total should follow the ingredient's calories")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(amount("Chicken Thighs", app), "100 g")
        app.swipeUp()
        XCTAssertTrue(app.switches["Save changes to recipe"].firstMatch.waitForExistence(timeout: 3))
    }

    private func total(_ range: ClosedRange<Int>, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", range.map { "\($0) calories" })).firstMatch
    }

    private func amount(_ food: String, _ app: XCUIApplication) -> String? {
        app.buttons["Serving of \(food)"].firstMatch.value as? String
    }

    @MainActor
    private func keep(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
