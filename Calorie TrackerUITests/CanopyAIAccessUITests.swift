import XCTest

/// Estimating on this iPhone. `phone` stands in for its model, so results don't depend on the Mac running the tests.
final class CanopyAIAccessUITests: XCTestCase {
    private typealias Object = [String: Any]
    private let calendar = Calendar.current
    private let bowl = UUID().uuidString, meat = UUID().uuidString, rice = UUID().uuidString

    private func quoted(_ value: Any) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func id(_ day: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    private func entry(_ name: String, _ calories: Int, _ protein: Int, _ amount: Double, _ unit: String, _ meal: String, _ date: Date, recipe: Object? = nil) -> Object {
        var entry: Object = [
            "id": UUID().uuidString, "name": name, "calories": calories, "nutrientValues": ["g_protein": protein, "g_carbs": calories / 12, "g_fat": calories / 30],
            "createdAt": date.timeIntervalSinceReferenceDate, "mealGroup": meal,
        ]
        if let recipe { entry["loggedRecipe"] = recipe } else { entry["servingAmount"] = amount; entry["servingUnit"] = unit }
        return entry
    }

    private func recipe(_ meatName: String) -> Object {
        func ingredient(_ id: String, _ name: String, _ calories: Int, _ nutrients: [String: Int]) -> Object {
            ["id": id, "name": name, "baseCalories": calories, "baseNutrients": nutrients, "baseServingAmount": 4, "servingUnit": "oz", "logMultiplier": 1]
        }
        return [
            "id": bowl, "name": "Rice Bowl", "servingAmount": 1, "servingUnit": "serving", "createdAt": 780_000_000, "lastUsedAt": 780_000_000,
            "ingredients": [
                ingredient(meat, meatName, 240, ["g_protein": 26, "g_carbs": 0, "g_fat": 14]),
                ingredient(rice, "Brown Rice", 150, ["g_protein": 3, "g_carbs": 32, "g_fat": 1]),
            ],
        ]
    }

    @MainActor
    private func launch(phone: String = "ready", environment: [String: String] = [:], extra: [String] = []) -> XCUIApplication {
        let today = calendar.startOfDay(for: Date())
        let foods: [(String, Int, Int, Double, String)] = [
            ("Grilled Chicken Breast", 280, 53, 6, "oz"), ("Greek Yogurt with Honey", 190, 20, 1, "cup"), ("Baked Salmon", 290, 34, 5, "oz"),
            ("Pasta with Meat Sauce", 520, 24, 300, "g"), ("Roasted Potatoes", 180, 5, 200, "g"), ("Turkey Slices", 120, 22, 4, "oz"),
        ]
        // Today's food is read from the log of days too.
        var archive: Object = [id(today): [entry("Eggs", 210, 18, 3, "egg", "breakfast", Date().addingTimeInterval(-60))]], goals: Object = [:], burned: Object = [:]
        for back in 1...40 {
            let day = calendar.date(byAdding: .day, value: -back, to: today)!
            let isWeekend = calendar.isDateInWeekend(day)
            var log = foods.enumerated().filter { ($0.offset + back) % 3 != 0 }.map { index, food in
                entry(food.0, food.1, food.2, food.3, food.4, ["lunch", "dinner", "snack"][index % 3], day.addingTimeInterval(Double(10 + index * 2) * 3600))
            }
            if back % 5 == 0 { log.append(entry("Rice Bowl", 390, 29, 1, "serving", "dinner", day.addingTimeInterval(68_400), recipe: recipe(back % 10 == 0 ? "Ground Turkey" : "Tofu"))) }
            log.append(entry("Oatmeal", isWeekend ? 1300 : 420, 12, 1, "bowl", "breakfast", day.addingTimeInterval(28_800)))
            archive[id(day)] = log
            goals[id(day)] = 1700
            burned[id(day)] = 2150
        }
        let weighIns: [Object] = (0...200).filter { $0 % 4 != 1 }.map { back in
            let date = calendar.date(byAdding: .day, value: -back, to: today)!.addingTimeInterval(back == 0 ? 1 : 25_200)
            return [
                "dayIdentifier": id(date), "representativePounds": 178 + Double(back) * 0.085 + [0.9, -0.7, 0.2, -0.4, 0.6][back % 5],
                "selectedSampleDate": date.timeIntervalSinceReferenceDate, "selectionMethod": "morningEarliest", "sampleCount": 1, "samples": [Object](),
            ]
        }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        func lift(_ date: Date) -> Object {
            ["id": UUID().uuidString, "exerciseType": "weightLifting", "durationMinutes": 45, "calories": 116, "createdAt": date.timeIntervalSinceReferenceDate]
        }
        let workouts: Object = [id(today): [lift(Date().addingTimeInterval(-60))], id(yesterday): [lift(yesterday.addingTimeInterval(64_800))]]
        let app = XCUIApplication()
        app.launchEnvironment["APP_UI"] = "canopy"
        app.launchEnvironment["AI_PHONE"] = phone
        app.launchEnvironment.merge(environment) { $1 }
        app.launchArguments += [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO",
            "-caloriePlanningModeRaw", "calorieBased", "-goalTypeRaw", "deficit", "-deficitCalories", "400",
            "-manualBMRCalories", "2150", "-useWeekendDeficit", "NO", "-dailyEntryArchiveData", quoted(archive), "-dailyCalorieGoalArchiveData", quoted(goals),
            "-dailyBurnedCalorieArchiveData", quoted(burned), "-healthWeighInsData", quoted(weighIns), "-dailyExerciseArchiveData", quoted(workouts),
            "-recipesData", quoted([recipe("Ground Beef")]), "-nutrientGoalsData", quoted(["g_protein": 150]),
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
    private func tap(_ button: XCUIElement, in app: XCUIApplication, scrolls: Bool = false, _ line: UInt = #line) {
        var tries = 0
        while scrolls, !(button.exists && button.isHittable), tries < 8 { app.swipeUp(velocity: .slow); tries += 1 }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(button)", line: line)
        button.tap()
    }

    private func starting(_ text: String) -> NSPredicate { NSPredicate(format: "label BEGINSWITH %@", text) }

    @MainActor
    private func search(_ text: String, in app: XCUIApplication) {
        let field = app.textFields.matching(NSPredicate(format: "label == 'Search' OR placeholderValue CONTAINS 'Search'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
    }

    @MainActor
    private func openSettings(in app: XCUIApplication) {
        tap(app.buttons["Goals"].firstMatch, in: app)
        tap(app.buttons["Settings"].firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOffline() {
        continueAfterFailure = false
        let app = launch(environment: ["AI_OFFLINE": "1"], extra: ["-estimateOnDeviceWhenOffline", "YES"])
        openSettings(in: app)
        tap(app.buttons["AI & permissions"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["AI & permissions"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches.matching(starting("Estimate on this iPhone when offline")).firstMatch.exists)
        picture("offline-on")
        tap(app.navigationBars.buttons.firstMatch, in: app)
        tap(app.navigationBars.buttons.firstMatch, in: app)
        tap(app.buttons["Add"].firstMatch, in: app)
        search("eggs, buttered toast, banana", in: app)
        app.typeText("\n")
        XCTAssertTrue(app.staticTexts.matching(starting("Estimated on this iPhone")).firstMatch.waitForExistence(timeout: 8))
        picture("offline-result")
    }
}
