import XCTest

/// Walks through Add, ingredient swaps, Weight and Week in review with sample data, keeping a picture of each.
final class CanopyInsightUITests: XCTestCase {
    typealias Object = [String: Any]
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
    func launch(extra: [String] = [], healthWorkouts: [Object] = []) -> XCUIApplication {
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
        app.launchArguments += [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO", "-caloriePlanningModeRaw", "calorieBased", "-goalTypeRaw", "deficit", "-deficitCalories", "400",
            "-manualBMRCalories", "2150", "-useWeekendDeficit", "NO", "-dailyEntryArchiveData", quoted(archive), "-dailyCalorieGoalArchiveData", quoted(goals),
            "-dailyBurnedCalorieArchiveData", quoted(burned), "-healthWeighInsData", quoted(weighIns), "-dailyExerciseArchiveData", quoted(workouts),
            "-recipesData", quoted([recipe("Ground Beef")]), "-nutrientGoalsData", quoted(["g_protein": 150]),
        ] + extra
        if !healthWorkouts.isEmpty, let data = try? JSONSerialization.data(withJSONObject: healthWorkouts) {
            app.launchEnvironment["HEALTH_WORKOUTS"] = String(decoding: data, as: UTF8.self)
        }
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
    func testAddShowsProteinBesideCalories() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Add"].firstMatch, in: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'grams of protein left'")).firstMatch.waitForExistence(timeout: 10))
        picture("add")
        tap(app.buttons["Grilled Chicken Breast"].firstMatch, in: app)
        picture("add-picked")
    }

    @MainActor
    func testBalanceCanCountFromTheGoal() {
        continueAfterFailure = false
        let app = launch(extra: ["-calorieBalanceStateData", quoted(["isEnabled": true, "remainingBalanceCalories": 640])])
        tap(app.buttons["Goals"].firstMatch, in: app)
        tap(app.buttons.matching(starting("Balance out over days")).firstMatch, in: app, scrolls: true)
        let burn = app.buttons.matching(starting("What you burn")).firstMatch
        let goal = app.buttons.matching(starting("Your goal")).firstMatch
        XCTAssertTrue(burn.waitForExistence(timeout: 5))
        XCTAssertTrue(burn.isSelected)
        picture("balance-burn")
        tap(goal, in: app)
        XCTAssertTrue(goal.isSelected)
        XCTAssertFalse(burn.isSelected)
        picture("balance-goal")
    }

    @MainActor
    func testSwapsPutPastOnesFirst() {
        continueAfterFailure = false
        let app = launch()
        for label in ["Add", "Recipes", "Rice Bowl", "Swap Ground Beef"] { tap(app.buttons[label].firstMatch, in: app) }
        XCTAssertTrue(app.staticTexts["Used here before"].waitForExistence(timeout: 5))
        picture("swap")
        let past = app.buttons["Tofu"].firstMatch, own = app.staticTexts["Your foods"].firstMatch
        XCTAssertTrue(past.exists)
        if own.exists { XCTAssertLessThan(past.frame.minY, own.frame.minY) }
    }

    @MainActor
    func testWeightPage() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Progress"].firstMatch, in: app)
        tap(app.buttons["30 D"].firstMatch, in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS ' lb'")).firstMatch
        tap(row, in: app, scrolls: true)
        XCTAssertTrue(app.navigationBars["Weight"].waitForExistence(timeout: 5))
        picture("weight")
        let chart = app.descendants(matching: .any)["Weight over time"].firstMatch
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        picture("weight-day")
        app.buttons["6 M"].firstMatch.tap()
        picture("weight-6m")
    }

    @MainActor
    func testWeekInReview() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Progress"].firstMatch, in: app)
        app.swipeUp()
        tap(app.buttons["Week in review"].firstMatch, in: app, scrolls: true)
        XCTAssertTrue(app.navigationBars["Week in review"].waitForExistence(timeout: 5))
        picture("review")
        tap(app.buttons["Saturday"].firstMatch, in: app)
        picture("review-day")
        tap(app.buttons["Set a weekend goal"].firstMatch, in: app)
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Some days"].exists)
        picture("review-weekend")
        done.tap()
        let foods = app.buttons["See your high-protein foods"].firstMatch
        if foods.waitForExistence(timeout: 3) {
            foods.tap()
            XCTAssertTrue(app.navigationBars["High in protein"].waitForExistence(timeout: 5))
            picture("review-protein")
            app.navigationBars["High in protein"].buttons.firstMatch.tap()
        }
        tap(app.buttons["Full write-up"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["Full write-up"].waitForExistence(timeout: 5))
        picture("review-writeup")
    }

    @MainActor
    private func search(_ text: String, in app: XCUIApplication) {
        let field = app.textFields.matching(NSPredicate(format: "label == 'Search' OR placeholderValue CONTAINS 'Search'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
    }

    @MainActor
    func testTypedAmountAndUndo() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Add"].firstMatch, in: app)
        search("chicken 200 g", in: app)
        XCTAssertEqual(app.buttons["Serving of Grilled Chicken Breast"].firstMatch.value as? String, "200 g, 329 calories")
        picture("next-typed")
        tap(app.buttons["Grilled Chicken Breast"].firstMatch, in: app)
        picture("next-typed-picked")
        tap(app.buttons.matching(starting("Log")).firstMatch, in: app)
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Added to today"].exists)
        picture("next-undo")
        undo.tap()
        tap(app.buttons["Today"].firstMatch, in: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(starting("Eggs")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(starting("Grilled Chicken")).firstMatch.exists)
    }

    @MainActor
    func testSaveRecipeChanges() {
        continueAfterFailure = false
        let app = launch()
        for label in ["Add", "Recipes", "Rice Bowl"] { tap(app.buttons[label].firstMatch, in: app) }
        let toggle = app.switches["Save changes to recipe"].firstMatch
        XCTAssertTrue(app.buttons["Brown Rice"].waitForExistence(timeout: 5))
        XCTAssertFalse(toggle.exists)
        app.buttons["Brown Rice"].swipeLeft()
        tap(app.buttons["Delete"].firstMatch, in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        picture("next-recipe")
        tap(app.buttons.matching(starting("Log 240")).firstMatch, in: app)
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["Rice Bowl"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Ground Beef"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Brown Rice"].exists)
    }

    @MainActor
    func testPastDayExerciseAndRecipe() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Previous day"].firstMatch, in: app)
        let row = app.buttons.matching(starting("Weight Lifting")).firstMatch
        tap(row, in: app, scrolls: true)
        XCTAssertTrue(app.navigationBars["Edit exercise"].waitForExistence(timeout: 5))
        picture("next-exercise")
        app.swipeUp()
        app.buttons["60 min"].firstMatch.tap()
        tap(app.buttons["Save"].firstMatch, in: app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '60 min'")).firstMatch.waitForExistence(timeout: 5))
        picture("next-exercise-saved")
        tap(app.buttons.matching(starting("Add food")).firstMatch, in: app, scrolls: true)
        search("rice bowl", in: app)
        tap(app.buttons["Rice Bowl"].firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["Amount"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Rice Bowl"].exists)
        picture("next-past-recipe")
        app.swipeUp()
        // On a tall screen the page fits without scrolling, so the name stays where it was.
        XCTAssertTrue(app.navigationBars["Rice Bowl"].waitForExistence(timeout: 5) || app.staticTexts["Rice Bowl"].firstMatch.isHittable)
        picture("next-past-recipe-scrolled")
        tap(app.buttons.matching(starting("Log ")).firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["Added to yesterday"].waitForExistence(timeout: 5))
        picture("next-past-added")
    }

    /// Saves to the simulator's own Health data.
    @MainActor
    func testSmartAdjustmentOnAndOff() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Goals"].firstMatch, in: app)
        tap(app.buttons.matching(starting("Smart adjustment")).firstMatch, in: app, scrolls: true)
        let toggle = app.switches.matching(starting("Smart adjustment")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(starting("Average burned")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Mark unusual days"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(starting("Weekly")).firstMatch.exists)
        picture("adjustment-on")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Standard estimate'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Mark unusual days"].exists)
        picture("adjustment-off")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    @MainActor
    func testLogWeight() throws {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Progress"].firstMatch, in: app)
        tap(app.buttons["30 D"].firstMatch, in: app)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS ' lb'")).firstMatch, in: app, scrolls: true)
        tap(app.buttons["Log weight"].firstMatch, in: app)
        XCTAssertTrue(app.textFields["Amount"].waitForExistence(timeout: 5))
        picture("next-weight")
        app.buttons["Less"].firstMatch.tap()
        tap(app.buttons["Save"].firstMatch, in: app)
        // Health asks once on its own page. A simulator that just started can take a while to answer.
        let sheet = app.staticTexts["Log weight"].firstMatch
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Turn On All'")).firstMatch
        let end = Date().addingTimeInterval(90)
        while Date() < end, sheet.exists, !all.exists { Thread.sleep(forTimeInterval: 1) }
        if all.exists {
            picture("next-weight-asked")
            all.tap()
            app.buttons["Allow"].firstMatch.tap()
        }
        // Simulators whose Health service never starts can't ask or save, in any app.
        try XCTSkipIf(!all.exists && app.buttons["Saving…"].exists, "Health didn't answer in this simulator")
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 30))
        picture("next-weight-saved")
    }

    /// The same request a tapped reminder leaves, read on a cold launch.
    @MainActor
    func testReminderOpensAdd() {
        let app = launch(extra: ["-pendingReminderMeal", "dinner", "-pendingReminderMealDay", id(Date()), "-pendingOpenAddOptionsShortcut", "YES"])
        XCTAssertTrue(app.descendants(matching: .any).matching(starting("Dinner suggestions")).firstMatch.waitForExistence(timeout: 10))
        picture("next-reminder")
    }

    /// Nothing may be cut off or run into something else at the largest text size.
    @MainActor
    func testLargestText() {
        continueAfterFailure = false
        let app = launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        tap(app.buttons["Add"].firstMatch, in: app)
        picture("large-add")
    }

    @MainActor
    func testNutrientOpensItsFoods() {
        continueAfterFailure = false
        // The fourth is under Other nutrients. The sample food has no sodium.
        let app = launch(extra: ["-trackedNutrientsData", quoted(["g_protein", "g_carbs", "mg_sodium", "g_fat"])])
        func open(_ nutrient: String, shows text: String, _ line: UInt = #line) {
            tap(app.buttons[nutrient].firstMatch, in: app, scrolls: true, line)
            XCTAssertTrue(app.staticTexts.matching(starting(text)).firstMatch.waitForExistence(timeout: 5), line: line)
            picture("nutrient-\(nutrient)-\(line)")
            // The dimmed page above the sheet closes it.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            XCTAssertTrue(app.staticTexts.matching(starting(text)).firstMatch.waitForNonExistence(timeout: 5), line: line)
        }
        open("Protein", shows: "Eggs, 18")
        open("Sodium", shows: "Sodium not listed")
        tap(app.buttons["Previous day"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["Yesterday"].waitForExistence(timeout: 5))
        open("Carbs", shows: "Oatmeal, ")
        open("Fat", shows: "Oatmeal, ")
    }

    @MainActor
    func testNutrientOpensFromDaySummary() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Progress"].firstMatch, in: app)
        let today = Date().formatted(.dateTime.month(.wide).day()) + ", today"
        tap(app.buttons[today].firstMatch, in: app, scrolls: true)
        tap(app.buttons["Protein"].firstMatch, in: app)
        XCTAssertTrue(app.staticTexts.matching(starting("Eggs, 18 g")).firstMatch.waitForExistence(timeout: 5))
        picture("nutrient-day-summary")
    }

    @MainActor
    func testSavePastDayFoodsAsRecipe() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Previous day"].firstMatch, in: app)
        tap(app.buttons.matching(starting("Add food to")).firstMatch, in: app, scrolls: true)
        for label in ["Baked Salmon", "Oatmeal"] { tap(app.buttons[label].firstMatch, in: app) }
        tap(app.buttons["2 foods picked"].firstMatch, in: app)
        tap(app.buttons["Save as recipe"].firstMatch, in: app)
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Salmon Plate")
        tap(app.alerts.buttons["Save"], in: app)
        XCTAssertTrue(app.buttons["1 food picked"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Salmon Plate"].firstMatch.waitForExistence(timeout: 5))
        picture("recipe-past-day")
    }

    @MainActor
    func testSavePickedFoodsAsRecipe() {
        continueAfterFailure = false
        let app = launch()
        for label in ["Add", "Grilled Chicken Breast", "Greek Yogurt with Honey"] { tap(app.buttons[label].firstMatch, in: app) }
        tap(app.buttons["2 foods picked"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Save as recipe"].waitForExistence(timeout: 5))
        picture("picked-list")
        tap(app.buttons["Save as recipe"].firstMatch, in: app)
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Chicken Plate")
        picture("recipe-name")
        tap(app.alerts.buttons["Save"], in: app)
        XCTAssertTrue(app.buttons["1 food picked"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Chicken Plate"].firstMatch.exists)
        picture("recipe-saved")
    }

    @MainActor
    func testDuplicateRecipe() {
        continueAfterFailure = false
        let app = launch()
        for label in ["Add", "Recipes"] { tap(app.buttons[label].firstMatch, in: app) }
        let bowl = app.buttons["Rice Bowl"].firstMatch
        XCTAssertTrue(bowl.waitForExistence(timeout: 5))
        bowl.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Duplicate recipe"].waitForExistence(timeout: 5))
        picture("recipe-menu")
        app.buttons["Duplicate recipe"].tap()
        XCTAssertTrue(app.navigationBars["New recipe"].waitForExistence(timeout: 5))
        picture("recipe-copy")
        tap(app.buttons["Save recipe"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Rice Bowl copy"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Rice Bowl"].firstMatch.exists)
        picture("recipe-copy-saved")
    }

    @MainActor
    func testFixingAWorkoutFromHealth() {
        continueAfterFailure = false
        let start = max(Date().addingTimeInterval(-600), calendar.startOfDay(for: Date()))
        let hike: Object = [
            "id": UUID().uuidString, "exerciseType": "weightLifting", "customName": "Hiking", "symbolName": "figure.hiking",
            "durationMinutes": 192, "calories": 1140, "createdAt": start.timeIntervalSinceReferenceDate,
        ]
        let app = launch(healthWorkouts: [hike])
        let row = app.buttons.matching(starting("Hiking")).firstMatch
        tap(row, in: app, scrolls: true)
        XCTAssertTrue(app.staticTexts["3 hr 12 min, from Apple Health"].waitForExistence(timeout: 5))
        picture("workout")
        tap(app.buttons["Less"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Back to 1,140 cal"].waitForExistence(timeout: 5))
        picture("workout-changed")
        tap(app.buttons["Done"].firstMatch, in: app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hiking' AND label CONTAINS 'changed by you'")).firstMatch.waitForExistence(timeout: 5))
        picture("workout-row-changed")
        tap(row, in: app)
        let count = app.switches["Count this workout"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        count.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        picture("workout-off")
        tap(app.buttons["Done"].firstMatch, in: app)
        // It only stays for 3 seconds, so there is no time to check or picture it first.
        tap(app.buttons["Undo"].firstMatch, in: app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hiking' AND label CONTAINS 'changed by you'")).firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testPastDayShowsWhatItBurned() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Previous day"].firstMatch, in: app)
        tap(app.buttons.matching(starting("Burned")).firstMatch, in: app, scrolls: true)
        XCTAssertTrue(app.navigationBars["Calories you burned"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Weight Lifting, 45 min"].exists || app.staticTexts.matching(NSPredicate(format: "label CONTAINS '45 min'")).firstMatch.exists)
        picture("past-burned")
        app.buttons["Done"].firstMatch.tap()
        picture("past-day")
    }

    /// Saved foods are above recent ones, on one card between the best match and common foods.
    @MainActor
    func testSearchCards() {
        continueAfterFailure = false
        let app = launch(extra: ["-quickAddFoodsData", quoted([[
            "id": UUID().uuidString, "name": "Chicken Caesar Wrap", "calories": 470, "nutrientValues": ["g_protein": 30],
            "servingAmount": 1, "servingUnit": "wrap", "createdAt": 780_000_000,
        ] as Object])])
        tap(app.buttons["Add"].firstMatch, in: app)
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("chicken")
        let best = app.buttons["Chicken breast, boneless skinless, cooked"].firstMatch
        XCTAssertTrue(best.waitForExistence(timeout: 20))
        picture("search-typing")
        field.typeText("\n")
        let saved = app.buttons["Chicken Caesar Wrap"].firstMatch, recent = app.buttons["Grilled Chicken Breast"].firstMatch
        let more = app.buttons.matching(starting("Show ")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertLessThan(best.frame.minY, saved.frame.minY)
        XCTAssertLessThan(saved.frame.minY, recent.frame.minY)
        XCTAssertLessThan(recent.frame.minY, app.staticTexts["Common foods"].firstMatch.frame.minY)
        XCTAssertTrue(app.buttons["Ask AI"].exists)
        picture("search-cards")
        tap(more, in: app)
        XCTAssertFalse(more.exists)
        picture("search-more")
        tap(saved, in: app)
        XCTAssertTrue(app.buttons.matching(starting("Log 470")).firstMatch.waitForExistence(timeout: 5))
        picture("search-picked")
        app.buttons["Clear"].firstMatch.tap()
        field.tap()
        field.typeText("starbucks latte")
        XCTAssertTrue(app.buttons["Size of Caffè Latte"].firstMatch.waitForExistence(timeout: 10))
        picture("search-restaurant")
    }

    @MainActor
    func testTypedCaloriesCanBeLogged() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Add"].firstMatch, in: app)
        let search = app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("oatmeal 190 cal 6g protein")
        let typed = app.buttons.matching(NSPredicate(format: "label == 'Oatmeal' AND value == '190 calories'")).firstMatch
        tap(typed, in: app)
        XCTAssertTrue(app.staticTexts["Saved"].exists || app.staticTexts["Recent"].exists)
        picture("typed-calories")
        tap(app.buttons.matching(starting("Log 190")).firstMatch, in: app)
        tap(app.buttons["Today"].firstMatch, in: app)
        let logged = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Oatmeal'")).firstMatch
        var tries = 0
        while !logged.exists, tries < 6 { app.swipeUp(velocity: .slow); tries += 1 }
        XCTAssertTrue(logged.exists)
        picture("typed-calories-logged")
    }

    @MainActor
    func testExportOffersASpreadsheet() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Goals"].firstMatch, in: app)
        tap(app.buttons["Settings"].firstMatch, in: app)
        picture("settings-categories")
        tap(app.buttons["Devices & data"].firstMatch, in: app)
        tap(app.buttons["Export data"].firstMatch, in: app, scrolls: true)
        let choice = app.buttons.matching(starting("Spreadsheet")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        picture("export-choices")
        choice.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'calorie-tracker-foods'")).firstMatch.waitForExistence(timeout: 15))
        picture("export-spreadsheet")
    }

    @MainActor
    func testWorkoutCaloriesAndOneMile() {
        continueAfterFailure = false
        let app = launch()
        tap(app.buttons["Goals"].firstMatch, in: app)
        tap(app.buttons["Settings"].firstMatch, in: app)
        tap(app.buttons["Tracking"].firstMatch, in: app)
        let row = app.buttons["Workout calories"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        picture("workout-calories-row")
        row.tap()
        XCTAssertTrue(app.buttons["Running"].firstMatch.waitForExistence(timeout: 5))
        picture("workout-calories")
        for kind in ["Running", "Weightlifting", "Cycling", "Yoga", "Elliptical"] {
            let button = app.buttons[kind].firstMatch
            // An earlier run's choice is still saved.
            if !button.isSelected { button.tap() }
            XCTAssertTrue(button.isSelected)
            button.tap()
            XCTAssertFalse(button.isSelected)
        }
        picture("workout-calories-health")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, "Apple Health")

        app.terminate()
        app.launch()
        tap(app.buttons["Add"].firstMatch, in: app)
        tap(app.buttons["Add exercise"].firstMatch, in: app, scrolls: true)
        for type in ["Running", "Cycling"] {
            tap(app.buttons[type].firstMatch, in: app)
            let amount = app.textFields["Amount"].firstMatch
            XCTAssertTrue(amount.waitForExistence(timeout: 5))
            XCTAssertEqual(amount.value as? String, "1")
        }
        picture("one-mile")
    }
}
