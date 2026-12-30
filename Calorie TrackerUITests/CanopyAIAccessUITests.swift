import XCTest

/// Goes to every place Pro estimates matter, with some left, with none, and subscribed, keeping a picture of each.
/// `phone` stands in for what the iPhone's own model can do, so results don't depend on the Mac running the tests.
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
    private func launch(_ plan: String, phone: String = "ready", environment: [String: String] = [:], extra: [String] = []) -> XCUIApplication {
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
        app.launchEnvironment["AI_PLAN"] = plan
        app.launchEnvironment["AI_PHONE"] = phone
        app.launchEnvironment.merge(environment) { $1 }
        app.launchArguments += [
            "-hasCompletedOnboarding", "YES", "-whatsNewSeen", "2.0", "-sharesFoods", "NO",
            "-caloriePlanningModeRaw", "calorieBased", "-goalTypeRaw", "deficit", "-deficitCalories", "400",
            "-manualBMRCalories", "2150", "-useWeekendDeficit", "NO", "-dailyEntryArchiveData", quoted(archive), "-dailyCalorieGoalArchiveData", quoted(goals),
            "-dailyBurnedCalorieArchiveData", quoted(burned), "-healthWeighInsData", quoted(weighIns), "-dailyExerciseArchiveData", quoted(workouts),
            "-recipesData", quoted([recipe("Ground Beef")]), "-nutrientGoalsData", quoted(["g_protein": 150]), "-canopy.toldAboutPhoneEstimates", "NO",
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
    private func sheet(_ title: String, _ name: String, in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 15))
        picture(name)
    }

    @MainActor
    private func openAISettings(in app: XCUIApplication) {
        tap(app.buttons["Goals"].firstMatch, in: app)
        tap(app.buttons["Settings"].firstMatch, in: app)
        tap(app.buttons.matching(starting("AI & permissions")).firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["Google AI"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSearchWithFreeTries() {
        continueAfterFailure = false
        let app = launch("free")
        tap(app.buttons["Add"].firstMatch, in: app)
        search("chicken burrito", in: app)
        app.typeText("\n")
        XCTAssertTrue(app.staticTexts["5 Pro left"].waitForExistence(timeout: 8))
        picture("free-search")
    }

    @MainActor
    func testSettingsWithFreeTries() {
        continueAfterFailure = false
        let app = launch("free3")
        openAISettings(in: app)
        XCTAssertTrue(app.staticTexts["3 Pro estimates left"].exists)
        picture("free-settings")
        tap(app.buttons["See plans"].firstMatch, in: app)
        sheet("Get Pro estimates", "free-plans", in: app)
    }

    /// What App Review met: the plan can't be checked, as when offline, and the plans must still be there.
    @MainActor
    func testPlansWhenThePlanIsUnknown() {
        continueAfterFailure = false
        let app = launch("")
        openAISettings(in: app)
        XCTAssertTrue(app.staticTexts["Restore purchases"].exists || app.buttons["Restore purchases"].exists)
        picture("unknown-settings")
        tap(app.buttons["See plans"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Subscribe"].waitForExistence(timeout: 5))
        picture("unknown-plans")
    }

    @MainActor
    func testAddOnceLocked() {
        continueAfterFailure = false
        let app = launch("used", phone: "none")
        tap(app.buttons["Add"].firstMatch, in: app)
        picture("locked-add")
        tap(app.buttons["Use a photo, needs a subscription"].firstMatch, in: app)
        sheet("Log food with AI", "locked-photo-sheet", in: app)
        tap(app.buttons["Close"].firstMatch, in: app)
        search("taco soup", in: app)
        app.typeText("\n")
        let ask = app.buttons.matching(starting("Ask AI")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        picture("locked-search")
        ask.tap()
        sheet("Log food with AI", "locked-typed-sheet", in: app)
        let monthly = app.buttons.matching(starting("Monthly")).firstMatch
        monthly.tap()
        XCTAssertTrue(app.staticTexts["Renews every month until you cancel in the App Store."].waitForExistence(timeout: 3))
        picture("locked-monthly")
        tap(app.buttons["Subscribe"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Subscribe"].waitForNonExistence(timeout: 5))
        tap(app.buttons["Clear"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Use a photo"].waitForExistence(timeout: 5))
        openAISettings(in: app)
        XCTAssertTrue(app.buttons["Manage"].waitForExistence(timeout: 5))
        // Previews have no renewal date.
        XCTAssertTrue(app.staticTexts.matching(starting("Monthly")).firstMatch.exists)
        picture("subscribed-settings")
    }

    /// Out of Pro estimates: told once, and nothing is locked.
    @MainActor
    func testDescribingMovesToThePhoneOnce() {
        continueAfterFailure = false
        let app = launch("used")
        tap(app.buttons["Add"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Use a photo"].waitForExistence(timeout: 5))
        search("eggs, buttered toast, banana", in: app)
        app.typeText("\n")
        tap(app.buttons.matching(starting("Ask AI")).firstMatch, in: app)
        sheet("Estimates now run on this iPhone", "moved-typed", in: app)
        tap(app.buttons["Get Pro estimates"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Subscribe"].waitForExistence(timeout: 5))
        picture("moved-plans")
        tap(app.buttons["Close"].firstMatch, in: app)
        XCTAssertTrue(app.staticTexts.matching(starting("Estimated on this iPhone")).firstMatch.waitForExistence(timeout: 8))
        picture("moved-typed-result")
        tap(app.buttons["Clear"].firstMatch, in: app)
        search("oatmeal, banana", in: app)
        app.typeText("\n")
        tap(app.buttons.matching(starting("Ask AI")).firstMatch, in: app)
        XCTAssertTrue(app.staticTexts.matching(starting("Estimated on this iPhone")).firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Estimates now run on this iPhone"].exists)
    }

    @MainActor
    func testSettingsOnThePhone() {
        continueAfterFailure = false
        let app = launch("used")
        openAISettings(in: app)
        XCTAssertTrue(app.staticTexts["Free estimates on this iPhone"].exists)
        XCTAssertTrue(app.staticTexts["Portion units"].exists)
        picture("moved-settings")
    }

    @MainActor
    func testAppleIntelligenceOff() {
        continueAfterFailure = false
        let app = launch("used", phone: "off")
        tap(app.buttons["Add"].firstMatch, in: app)
        tap(app.buttons["Use a photo, needs a subscription"].firstMatch, in: app)
        sheet("Turn on Apple Intelligence", "turn-on", in: app)
        tap(app.buttons["Get Pro estimates"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Subscribe"].waitForExistence(timeout: 5))
    }

    /// An iPhone that could make its own estimates, on iOS 26.
    @MainActor
    func testNeedsUpdate() {
        continueAfterFailure = false
        let app = launch("used", phone: "old")
        tap(app.buttons["Add"].firstMatch, in: app)
        tap(app.buttons["Use a photo, needs a subscription"].firstMatch, in: app)
        sheet("Update to iOS 27", "update", in: app)
        tap(app.buttons["Get Pro estimates"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Subscribe"].waitForExistence(timeout: 5))
        picture("update-plans")
    }

    /// Works without a plan too.
    @MainActor
    func testOffline() {
        continueAfterFailure = false
        let app = launch("", environment: ["AI_OFFLINE": "1"], extra: ["-estimateOnDeviceWhenOffline", "YES"])
        openAISettings(in: app)
        XCTAssertTrue(app.navigationBars["AI & permissions"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches.matching(starting("Estimate on this iPhone when offline")).firstMatch.exists)
        picture("offline-on")
        tap(app.navigationBars.buttons.firstMatch, in: app)
        tap(app.navigationBars.buttons.firstMatch, in: app)
        tap(app.buttons["Add"].firstMatch, in: app)
        search("eggs, buttered toast, banana", in: app)
        app.typeText("\n")
        XCTAssertTrue(app.staticTexts.matching(starting("Estimated on this iPhone")).firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["See plans"].exists)
        picture("offline-result")
    }

    @MainActor
    func testReviewOnceLocked() {
        continueAfterFailure = false
        let app = launch("used", phone: "none")
        tap(app.buttons["Progress"].firstMatch, in: app)
        app.swipeUp()
        tap(app.buttons["Week in review"].firstMatch, in: app, scrolls: true)
        let row = app.buttons.matching(starting("Full write-up")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        picture("locked-review")
        row.tap()
        sheet("Get your full write-up", "locked-review-sheet", in: app)
    }

    @MainActor
    func testNutrientsOnceLocked() {
        continueAfterFailure = false
        let app = launch("used", phone: "none", extra: ["-trackedNutrientsData", quoted(["g_protein", "mg_sodium"])])
        tap(app.buttons.matching(starting("Sodium")).firstMatch, in: app, scrolls: true)
        let estimate = app.buttons.matching(starting("Estimate with AI")).firstMatch
        XCTAssertTrue(estimate.waitForExistence(timeout: 5))
        picture("locked-nutrients")
        estimate.tap()
        sheet("Fill in missing nutrients", "locked-nutrients-sheet", in: app)
    }

    @MainActor
    func testSettingsOnceLocked() {
        continueAfterFailure = false
        let app = launch("used", phone: "none")
        openAISettings(in: app)
        XCTAssertFalse(app.staticTexts["Portion units"].exists)
        picture("locked-settings")
    }

    @MainActor
    func testFreeList() {
        continueAfterFailure = false
        let app = launch("included")
        openAISettings(in: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Included for you' OR value CONTAINS 'Included for you'")).firstMatch.waitForExistence(timeout: 5))
        picture("included-settings")
    }

    @MainActor
    func testEnded() {
        continueAfterFailure = false
        let app = launch("ended")
        sheet("Your AI subscription ended", "ended", in: app)
        tap(app.buttons["See plans"].firstMatch, in: app)
        sheet("Get Pro estimates", "ended-plans", in: app)
    }

    /// Without a known plan nothing is locked, but the plans can still be found.
    @MainActor
    func testOffByDefault() {
        continueAfterFailure = false
        let app = launch("")
        tap(app.buttons["Add"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Use a photo"].waitForExistence(timeout: 5))
        openAISettings(in: app)
        XCTAssertTrue(app.staticTexts["Estimates"].exists)
        XCTAssertTrue(app.staticTexts["Subscription"].exists)
        picture("off-settings")
    }
}
