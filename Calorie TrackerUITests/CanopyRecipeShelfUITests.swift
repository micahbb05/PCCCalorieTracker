import XCTest

/// Opens the Recipes list, where the ones usually logged to this meal come first.
final class CanopyRecipeShelfUITests: XCTestCase {
    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor
    func testRecipesForThisMealComeFirst() {
        continueAfterFailure = false
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let days = DateFormatter()
        days.calendar = calendar
        days.timeZone = calendar.timeZone
        days.dateFormat = "yyyy-MM-dd"

        // Two for each meal, so there is a group whatever time the test runs.
        let meals: [(meal: String, plural: String, hour: Double, names: [String])] = [
            ("breakfast", "breakfasts", 8, ["Overnight Oats", "Egg Wrap"]), ("lunch", "lunches", 12, ["Turkey Sandwich", "Tuna Salad"]),
            ("dinner", "dinners", 18, ["Chicken Rice Bowl", "Turkey Chili"]), ("snack", "snacks", 21, ["Protein Shake", "Trail Mix"]),
        ]
        var recipes: [[String: Any]] = [], archive: [String: [[String: Any]]] = [:]
        for (index, group) in meals.enumerated() {
            for (place, name) in group.names.enumerated() {
                let recipe: [String: Any] = [
                    "id": UUID().uuidString, "name": name, "servingAmount": 1, "servingUnit": "serving", "createdAt": 780_000_000, "lastUsedAt": 780_000_000,
                    "ingredients": [["id": UUID().uuidString, "name": "Base", "baseCalories": 400, "baseNutrients": ["g_protein": 30],
                                     "baseServingAmount": 1, "servingUnit": "serving", "logMultiplier": 1] as [String: Any]],
                ]
                recipes.append(recipe)
                for back in 1...3 {
                    let day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -(back * 2 + place), to: Date())!)
                    archive[days.string(from: day), default: []].append([
                        "id": UUID().uuidString, "name": name, "calories": 400, "nutrientValues": ["g_protein": 30], "loggedRecipe": recipe,
                        "createdAt": day.addingTimeInterval((group.hour + Double(index) / 10) * 3600).timeIntervalSinceReferenceDate, "mealGroup": group.meal,
                    ])
                }
            }
        }
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchArguments += ["-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-recipesData", quoted(recipes), "-dailyEntryArchiveData", quoted(archive)]
        app.launch()
        let deny = app.buttons["Don’t Allow"].firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }

        XCTAssertTrue(app.buttons["Add"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["Add"].firstMatch.tap()
        let shelf = app.buttons["Recipes"].firstMatch
        XCTAssertTrue(shelf.waitForExistence(timeout: 15))
        shelf.tap()

        XCTAssertTrue(app.staticTexts["Other recipes"].waitForExistence(timeout: 10))
        let shown = meals.filter { app.staticTexts["Your \($0.plural)"].exists }
        XCTAssertEqual(shown.count, 1)
        let others = app.staticTexts["Other recipes"].firstMatch.frame.minY
        for group in meals {
            for name in group.names {
                let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
                if group.meal == shown[0].meal {
                    XCTAssertLessThan(row.frame.minY, others, name)
                } else if row.exists {
                    XCTAssertGreaterThan(row.frame.minY, others, name)
                }
            }
        }
        XCTAssertTrue(app.buttons["New recipe"].exists)

        Thread.sleep(forTimeInterval: 0.8)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "recipes"
        picture.lifetime = .keepAlways
        add(picture)
    }
}
