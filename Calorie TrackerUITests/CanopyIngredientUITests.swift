import XCTest

final class CanopyIngredientUITests: XCTestCase {
    @MainActor
    func testZeroIngredientAmount() {
        continueAfterFailure = false
        let recipes = """
        [{"id":"EE4FF417-D0F4-47AB-9BC1-27DF59B8180C","name":"Test Soup","createdAt":800000000,"lastUsedAt":800000000,
        "ingredients":[{"id":"A73157EA-D120-46FD-BA65-A733C4BEF248","name":"Test Onion",
        "baseCalories":40,"baseNutrients":{},"baseServingAmount":1,"servingUnit":"serving","logMultiplier":1}]}]
        """
        let quoted = "\"" + recipes.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += ["-hasCompletedOnboarding", "YES", "-recipesData", quoted]
        app.launch()
        let deny = app.buttons["Don’t Allow"].firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }
        for label in ["Add", "Recipes", "Test Soup", "Serving of Test Onion"] {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), label)
            button.tap()
        }

        let amount = app.textFields["Amount"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("0")
        XCTAssertEqual(amount.value as? String, "0")
        let more = app.buttons["More"].firstMatch
        let less = app.buttons["Less"].firstMatch
        more.tap()
        XCTAssertEqual(amount.value as? String, "0.25")
        less.tap()
        less.tap()
        XCTAssertEqual(amount.value as? String, "0")

        more.tap()
        // The ruler runs directly below the amount buttons.
        let ruler = less.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 45, dy: 54))
        ruler.press(forDuration: 0.05, thenDragTo: ruler.withOffset(CGVector(dx: 120, dy: 0)))
        XCTAssertEqual(amount.value as? String, "0")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Serving of Test Onion"].firstMatch.tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "0")
    }
}
