import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyCookingTests: XCTestCase {
    private let bowl = ["Chicken Thighs, raw", "Jasmine Rice, dry", "Broccoli", "Soy Sauce", "Sesame Oil"]

    /// Each step with its amounts written as the ingredient's number.
    private func read(_ steps: [String], _ ingredients: [String]) -> [String] {
        CanopyCookingGuide(steps: steps, ingredients: ingredients).steps.map { step in
            var text = step.text
            for mention in step.mentions.reversed() { text.insert(contentsOf: " [\(mention.ingredient)]", at: mention.end) }
            return text
        }
    }

    // MARK: - Ingredients in steps

    func testAmountsFollowTheFirstMentionOfEachIngredient() {
        XCTAssertEqual(read([
            "Rinse the rice, then simmer it.", "Slice the chicken and sear it in the sesame oil.",
            "Add the broccoli and soy sauce to the chicken.", "Spoon it over the rice.",
        ], bowl), [
            "Rinse the rice [1], then simmer it.", "Slice the chicken [0] and sear it in the sesame oil [4].",
            "Add the broccoli [2] and soy sauce [3] to the chicken.", "Spoon it over the rice.",
        ])
        XCTAssertEqual(read(["Mix everything."], bowl), ["Mix everything."])
    }

    func testPluralsAndCapitals() {
        XCTAssertEqual(read(["Dice the Tomatoes and onions."], ["Tomato", "Yellow Onion"]), ["Dice the Tomatoes [0] and onions [1]."])
    }

    func testCuttingAndPouringAreNotAmounts() {
        for verb in ["Slice", "Drizzle", "Quarter", "Splash", "Rest"] {
            XCTAssertEqual(read(["\(verb) the chicken."], bowl), ["\(verb) the chicken [0]."], verb)
        }
        for step in ["Add a slice of the chicken.", "Add 2 slices chicken.", "Serve with a quarter of the chicken.", "Add the rest of the chicken."] {
            XCTAssertEqual(read([step], bowl), [step], step)
        }
    }

    func testOtherFoodsWithTheSameWordAreLeftAlone() {
        XCTAssertEqual(read(["Pour in the chicken broth."], bowl), ["Pour in the chicken broth."])
        XCTAssertEqual(read(["Stir in peanut butter."], ["Butter"]), ["Stir in peanut butter."])
        XCTAssertEqual(read(["Season with black pepper."], ["Bell Pepper"]), ["Season with black pepper."])
        XCTAssertEqual(read(["Pour the sauce on top."], bowl), ["Pour the sauce on top."])
    }

    func testWordsThatFitTwoIngredientsAreLeftAlone() {
        XCTAssertEqual(read(["Heat the oil."], ["Olive Oil", "Sesame Oil"]), ["Heat the oil."])
        XCTAssertEqual(read(["Add rice."], ["Rice", "Rice Vinegar"]), ["Add rice [0]."])
    }

    func testPartOfAnIngredientNeverShowsAllOfIt() {
        for step in ["Melt half the butter.", "Melt the remaining butter.", "Melt half of the butter.", "Melt 2 tablespoons of butter.", "Melt some of the butter."] {
            let guide = CanopyCookingGuide(steps: [step, "Add the butter."], ingredients: ["Butter"])
            XCTAssertTrue(guide.steps.allSatisfy(\.mentions.isEmpty), step)
        }
    }

    // MARK: - Times in steps

    func testTimes() {
        let times: [(String, [Int])] = [
            ("Simmer for 15 minutes.", [900]), ("Bake 8 to 10 minutes.", [480]), ("Bake 8–10 mins", [480]), ("Rest 1 hour 30 minutes", [5400]),
            ("Chill 1 1/2 hours.", [5400]), ("Chill 1½ hours.", [5400]), ("Chill 1-1/2 hours.", [5400]), ("Chill half an hour.", [1800]),
            ("Chill ½ hour.", [1800]), ("Rest an hour and a half.", [5400]), ("Microwave 30 seconds.", [30]), ("A 20-minute simmer.", [1200]),
            ("Sear 6 minutes a side, then rest five minutes.", [360, 300]), ("Simmer, stirring every 5 minutes, for 1 hour.", [3600]),
            ("Bake at 350 degrees.", []), ("Cook a few minutes.", []), ("Add 2 minced cloves.", []), ("Chill 48 hours.", []),
            ("Cook 1/2 hour", [1800]),
        ]
        for (text, seconds) in times { XCTAssertEqual(CanopyCookingGuide.times(in: text), seconds, text) }
        XCTAssertEqual(CanopyCooking.length(5400), "1 hr 30 min")
        XCTAssertEqual(CanopyCooking.length(30), "30 sec")
    }

    // MARK: - Progress

    private let steps = ["One.", "Two."]

    private func emptyDefaults(_ name: String = #function) throws -> UserDefaults {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testProgressIsStillThereLaterAndStartsOverTheNextDay() throws {
        let defaults = try emptyDefaults()
        let recipe = Recipe(name: "Bowl"), id = recipe.id, now = Date()
        let cooking = CanopyCooking(defaults: defaults, rings: false)
        cooking.toggle(0, of: id, steps: steps, now: now)
        cooking.setAmount(2, of: id, steps: steps, now: now)
        cooking.start(480, step: 1, of: recipe, steps: steps, now: now)

        let reopened = CanopyCooking(defaults: defaults, rings: false)
        let progress = reopened.progress(on: id, steps: steps, now: now.addingTimeInterval(3600))
        XCTAssertEqual(progress.done, [0])
        XCTAssertEqual(progress.amount, 2)
        XCTAssertEqual(progress.timers.map(\.seconds), [480])
        XCTAssertTrue(reopened.progress(on: UUID(), steps: steps, now: now).done.isEmpty)
        XCTAssertTrue(reopened.progress(on: id, steps: ["Changed."], now: now).done.isEmpty)
        XCTAssertTrue(reopened.progress(on: id, steps: steps, now: now.addingTimeInterval(86_400)).done.isEmpty)
    }

    func testTickingAStepEndsItsTimer() throws {
        let recipe = Recipe(name: "Bowl"), cooking = CanopyCooking(defaults: try emptyDefaults(), rings: false)
        cooking.start(60, step: 0, of: recipe, steps: steps)
        cooking.start(90, step: 1, of: recipe, steps: steps)
        cooking.toggle(0, of: recipe.id, steps: steps)
        XCTAssertEqual(cooking.progress(on: recipe.id, steps: steps).timers.map(\.step), [1])
        XCTAssertEqual(cooking.running.map(\.timer.step), [1])
        cooking.stop(try XCTUnwrap(cooking.running.first).id)
        XCTAssertTrue(cooking.progress(on: recipe.id, steps: steps).timers.isEmpty)
        XCTAssertTrue(cooking.running.isEmpty)
    }

    func testAddingAMinute() throws {
        let recipe = Recipe(name: "Bowl"), now = Date(), cooking = CanopyCooking(defaults: try emptyDefaults(), rings: false)
        cooking.start(60, step: 0, of: recipe, steps: steps, now: now)
        let id = try XCTUnwrap(cooking.running.first).id
        cooking.addMinute(to: id, now: now)
        XCTAssertEqual(cooking.running.map(\.timer.end), [now.addingTimeInterval(120)])
        // Once it's done, the minute counts from now.
        cooking.addMinute(to: id, now: now.addingTimeInterval(300))
        let timer = try XCTUnwrap(cooking.running.first).timer
        XCTAssertEqual(timer.end, now.addingTimeInterval(360))
        XCTAssertEqual(timer.start, now)
        XCTAssertEqual(timer.seconds, 60)
        cooking.addMinute(to: UUID(), now: now)
        XCTAssertEqual(cooking.running.count, 1)
    }

    func testRunningTimersComeFromEveryRecipeAndLeadBackToIt() throws {
        let defaults = try emptyDefaults(), now = Date(), page = URL(string: "https://example.com/soup")
        let cooking = CanopyCooking(defaults: defaults, rings: false)
        // Ended too long ago to still show.
        cooking.start(60, step: 0, of: Recipe(name: "Old"), steps: steps, now: now.addingTimeInterval(-3600))
        cooking.start(900, step: 1, of: Recipe(name: "Bowl"), steps: steps, now: now)
        cooking.start(300, step: 0, of: Recipe(name: "Soup"), steps: ["Boil."], page: page, now: now)

        let running = CanopyCooking(defaults: defaults, rings: false).running
        XCTAssertEqual(running.map(\.recipe.name), ["Soup", "Bowl"])
        XCTAssertEqual(running.map(\.stepText), ["Boil.", "Two."])
        XCTAssertEqual(running.first?.recipe.page, page)

        // A finished timer doesn't hide one still going.
        XCTAssertEqual(CanopyCooking.next(in: running, at: now)?.recipe.name, "Soup")
        XCTAssertEqual(CanopyCooking.next(in: running, at: now.addingTimeInterval(400))?.recipe.name, "Bowl")
        XCTAssertEqual(CanopyCooking.next(in: running, at: now.addingTimeInterval(1000))?.recipe.name, "Bowl")
        XCTAssertNil(CanopyCooking.next(in: [], at: now))
    }

    func testTimersFromBeforeThisUpdateStillLoad() throws {
        let defaults = try emptyDefaults(), id = UUID(), now = Date().timeIntervalSinceReferenceDate
        let timer = #"{"id":"\#(UUID())","step":1,"seconds":60,"end":\#(now + 60)}"#
        let old = #"["\#(id)",{"steps":["One.","Two."],"done":[0],"updated":\#(now),"timers":[\#(timer)]}]"#
        defaults.set(Data(old.utf8), forKey: "canopyCookingData")
        let progress = CanopyCooking(defaults: defaults, rings: false).progress(on: id, steps: steps)
        XCTAssertEqual(progress.done, [0])
        XCTAssertEqual(progress.timers.count, 1)
    }
}
