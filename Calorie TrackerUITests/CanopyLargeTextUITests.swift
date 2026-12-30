import XCTest

/// Walks through logging food at an accessibility text size, keeping a picture of each step.
/// `LARGE_TEXT_SIZE` in the test runner's environment picks another size, such as `L` for the usual one.
final class CanopyLargeTextUITests: XCTestCase {
    private var size: String { ProcessInfo.processInfo.environment["LARGE_TEXT_SIZE"] ?? "AccessibilityXL" }

    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor
    private func launch() -> XCUIApplication {
        func day(_ offset: Int) -> String {
            let date = Calendar.current.date(byAdding: .day, value: -offset, to: Date())!
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        func food(_ name: String, _ calories: Int, _ protein: Int, _ amount: Double, _ unit: String, _ meal: String, daysAgo: Double = 0) -> [String: Any] {
            ["id": UUID().uuidString, "name": name, "calories": calories, "nutrientValues": ["g_protein": protein], "servingAmount": amount,
             "servingUnit": unit, "createdAt": Date().addingTimeInterval(-60 - daysAgo * 86400).timeIntervalSinceReferenceDate, "mealGroup": meal]
        }
        func ingredient(_ name: String, _ calories: Int, _ amount: Double, _ unit: String) -> [String: Any] {
            ["id": UUID().uuidString, "name": name, "baseCalories": calories, "baseNutrients": ["g_protein": 20],
             "baseServingAmount": amount, "servingUnit": unit, "logMultiplier": 1]
        }
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)",
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO",
            "-caloriePlanningModeRaw", "calorieBased", "-goalTypeRaw", "deficit", "-deficitCalories", "400",
            "-manualBMRCalories", "2150", "-nutrientGoalsData", quoted(["g_protein": 150]),
            "-dailyEntryArchiveData", quoted([
                day(0): [food("Jasmine Rice", 195, 4, 150, "g", "lunch"), food("Grilled Chicken Breast", 280, 52, 6, "oz", "lunch")],
                day(1): [food("Greek Yogurt", 150, 20, 1, "cup", "breakfast", daysAgo: 1), food("Turkey Sandwich", 420, 30, 1, "sandwich", "lunch", daysAgo: 1)],
                day(2): [food("Banana", 105, 1, 1, "banana", "snack", daysAgo: 2), food("Salmon Fillet", 350, 39, 6, "oz", "dinner", daysAgo: 2)],
            ]),
            "-quickAddFoodsData", quoted([[
                "id": UUID().uuidString, "name": "Protein Shake", "calories": 160, "nutrientValues": ["g_protein": 30], "servingAmount": 1,
                "servingUnit": "bottle", "createdAt": 780_000_000, "lastUsedAt": 780_000_000,
            ]]),
            "-recipesData", quoted([[
                "id": UUID().uuidString, "name": "Chicken Burrito Bowl", "servingAmount": 1, "servingUnit": "serving", "createdAt": 780_000_000,
                "lastUsedAt": 780_000_000,
                "ingredients": [ingredient("Chicken Thigh", 240, 5, "oz"), ingredient("White Rice", 205, 1, "cup"), ingredient("Black Beans", 110, 0.5, "cup")],
            ]]),
        ]
        app.launch()
        let deny = app.buttons["Don’t Allow"].firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }
        return app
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
    private func tap(_ element: XCUIElement, in app: XCUIApplication, _ line: UInt = #line) {
        // Rows below the screen don't exist yet.
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<6 where !element.exists || !element.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists, "\(element)", line: line)
        element.tap()
    }

    private func labelled(_ start: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    @MainActor
    func testToday() {
        let app = launch()
        picture("01-today")
        app.swipeUp(velocity: .slow)
        picture("02-today-foods")
        app.swipeUp(velocity: .slow)
        picture("03-today-end")
        tap(app.buttons["Previous day"].firstMatch, in: app)
        picture("04-yesterday")
    }

    @MainActor
    func testLogFoods() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Add"].firstMatch, in: app)
        picture("10-add")
        app.swipeUp(velocity: .slow)
        picture("11-add-foods")
        tap(app.buttons["Show more"].firstMatch, in: app)
        tap(app.buttons["Greek Yogurt"].firstMatch, in: app)
        picture("12-add-picked")
        tap(labelled("1 food", in: app), in: app)
        picture("13-picked-list")
        tap(app.buttons["Close"].firstMatch, in: app)
        // The Log bar covers it at first.
        app.swipeUp(velocity: .slow)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Serving of Greek'")).firstMatch, in: app)
        picture("14-amount")
        tap(app.buttons["Done"].firstMatch, in: app)
        tap(labelled("Log ", in: app), in: app)
        picture("15-logged")
    }

    @MainActor
    func testSearch() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Add"].firstMatch, in: app)
        let field = app.textFields.firstMatch
        tap(field, in: app)
        field.typeText("rice")
        picture("20-search-typing")
        tap(app.buttons["Jasmine Rice"].firstMatch, in: app)
        picture("21-search-picked")
    }

    @MainActor
    func testRecipe() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Add"].firstMatch, in: app)
        let shelf = app.buttons["Recipes"].firstMatch
        if shelf.waitForExistence(timeout: 2) {
            tap(shelf, in: app)
        } else {
            tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Recent' OR value CONTAINS 'Recent'")).firstMatch, in: app)
            picture("30-shelf-menu")
            tap(app.buttons["Recipes"].firstMatch, in: app)
        }
        picture("31-recipes")
        tap(app.buttons["Chicken Burrito Bowl"].firstMatch, in: app)
        picture("32-recipe")
        app.swipeUp(velocity: .slow)
        picture("33-recipe-ingredients")
        app.swipeUp()
        app.swipeUp()
        picture("34-recipe-end")
    }

    @MainActor
    func testEditors() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Jasmine Rice"].firstMatch, in: app)
        picture("40-edit-food")
        app.swipeUp()
        picture("41-edit-food-end")
    }

    @MainActor
    func testOtherTabs() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Progress"].firstMatch, in: app)
        picture("50-progress")
        app.swipeUp(velocity: .slow)
        picture("51-progress-more")
        tap(app.buttons["Goals"].firstMatch, in: app)
        picture("52-goals")
        app.swipeUp(velocity: .slow)
        picture("53-goals-more")
        tap(app.buttons["Today"].firstMatch, in: app)
        let exercise = app.buttons["Add exercise"].firstMatch
        for _ in 0..<8 where !exercise.isHittable { app.swipeUp(velocity: .slow) }
        tap(exercise, in: app)
        picture("54-exercise")
    }
}
