import XCTest
@testable import Calorie_Tracker

/// The goal that stays the same every day.
final class AdaptiveWeightGoalEngineTests: XCTestCase {
    private typealias Engine = AdaptiveWeightGoalEngine

    func testInitialTDEEUsesSelectedActivityMultiplier() {
        XCTAssertEqual(Engine.initialTDEE(bmrCalories: 1_800, activityLevel: .moderatelyActive), 2_790, accuracy: 0.001)
    }

    private func goal(_ pounds: Double, burned: Double = 2_500, resting: Int = 1_800) -> Int {
        Engine.suggestedCalories(tdeeCalories: burned, requestedWeeklyChangePounds: pounds, bmrCalories: resting)
    }

    func testPaceChangesTheGoalByWhatTheScreenSays() {
        XCTAssertEqual(goal(-1), 2_500 - 464)
        XCTAssertEqual(goal(0.5), 2_500 + 232)
        XCTAssertEqual(goal(0), 2_500)
        XCTAssertEqual(WeightPace.pounds(forCalories: WeightPace.calories(forPounds: 1.25)), 1.25, accuracy: 0.0001)
    }

    func testPaceAndGoalHaveLimits() {
        XCTAssertEqual(goal(-10, burned: 3_000), goal(-2, burned: 3_000))
        XCTAssertEqual(goal(-2, burned: 1_800, resting: 1_300), 1_200)
    }

    // MARK: - When it moves

    private func burn(_ learned: Double, held: Double?, movedOn: String?, foodDays: Int = 60, today: String = "2026-12-30") -> Double {
        Engine.burn(learned: learned, held: held, movedOn: movedOn, foodDays: foodDays, today: today).calories
    }

    func testItMovesDailyWhileSettling() {
        XCTAssertEqual(burn(2_310, held: 2_300, movedOn: "2026-12-29", foodDays: 20), 2_310)
        XCTAssertEqual(burn(2_310, held: nil, movedOn: nil), 2_310)
    }

    func testOnceSettledItMovesAtMostWeekly() {
        XCTAssertEqual(burn(2_360, held: 2_300, movedOn: "2026-12-24"), 2_300, "Six days later")
        XCTAssertEqual(burn(2_360, held: 2_300, movedOn: "2026-12-23"), 2_360, "A week later")
        XCTAssertEqual(burn(2_320, held: 2_300, movedOn: "2026-12-01"), 2_300, "Too small to matter")
        XCTAssertEqual(burn(2_600, held: 2_300, movedOn: "2026-12-01"), 2_400, "A step at a time")
    }

    func testAnEarlierEstimateIsLeftGradually() {
        XCTAssertEqual(burn(2_000, held: 2_300, movedOn: nil), 2_200)
    }

    // MARK: - Learning

    /// Really burns 2,400 a day and eats 2,000.
    private func days(_ count: Int, weighingEvery interval: Int = 1, activity: Int = 0) -> [LearnedBurnEngine.Day] {
        (0..<count).map { index in
            LearnedBurnEngine.Day(
                measured: (1_700, activity), intake: 2_000, digestion: 200,
                pounds: index.isMultiple(of: interval) ? 180 - Double(index) * 400 / LearnedBurnEngine.caloriesPerPound : nil
            )
        }
    }

    func testFoodAndWeightFindTheRealBurn() throws {
        for level in [TDEEActivityLevel.sedentary, .veryActive] {
            let result = try XCTUnwrap(LearnedBurnEngine.steady(from: days(120, weighingEvery: 2), level: level.multiplier, body: nil))
            XCTAssertEqual(Double(result.averageBurn), 2_400, accuracy: 25)
        }
    }

    func testItStartsFromUsualActivity() throws {
        let result = try XCTUnwrap(LearnedBurnEngine.steady(from: days(1), level: 1.55, body: nil))
        XCTAssertEqual(Double(result.averageBurn), 1_700 * 1.55, accuracy: 5)
        XCTAssertNil(LearnedBurnEngine.steady(from: [.init(measured: (1_700, 0), intake: 2_000)], level: 1.55, body: nil), "No weigh-ins")
        XCTAssertNil(LearnedBurnEngine.steady(from: [], level: 1.55, body: nil))
    }

    func testMeasuredActivityDoesNotChangeIt() {
        XCTAssertEqual(
            LearnedBurnEngine.steady(from: days(60), level: 1.4, body: nil),
            LearnedBurnEngine.steady(from: days(60, activity: 500), level: 1.4, body: nil)
        )
    }

    func testLeanPeopleLoseFewerCaloriesPerPound() {
        let body = LearnedBurnEngine.Body(heightInches: 70, age: 30, isMale: true)
        XCTAssertLessThan(LearnedBurnEngine.caloriesPerPound(at: 140, body: body), LearnedBurnEngine.caloriesPerPound(at: 260, body: body))
        XCTAssertEqual(LearnedBurnEngine.caloriesPerPound(at: 180, body: nil), 3_250)
    }

    // MARK: - Usual activity

    func testUsualActivityFromHealth() {
        XCTAssertNil(TDEEActivityLevel.matching(Array(repeating: (1_700, 300), count: 6)), "Too few days")
        XCTAssertEqual(TDEEActivityLevel.matching(Array(repeating: (1_700, 100), count: 28)), .lightlyActive)
        XCTAssertEqual(TDEEActivityLevel.matching(Array(repeating: (1_700, 500), count: 28)), .moderatelyActive)
        XCTAssertEqual(TDEEActivityLevel.matching(Array(repeating: (1_700, 1_100), count: 28)), .veryActive)
    }

    func testOlderSavedPlansStillOpen() throws {
        let saved = Data(#"{"weeklyChangePounds":-1,"activityLevel":"veryActive","estimatedTDEECalories":2600,"estimateConfidence":"High"}"#.utf8)
        let plan = try JSONDecoder().decode(WeightGoalState.self, from: saved)
        XCTAssertEqual(plan.estimatedTDEECalories, 2_600)
        XCTAssertNil(plan.burnMovedOn)
        XCTAssertNil(plan.hasPickedActivity)
    }

    // MARK: - Weigh-ins without Health

    @MainActor
    func testReadingHealthKeepsTypedWeighIns() {
        func health(_ day: String, _ pounds: Double) -> HealthWeighInDay {
            .init(
                dayIdentifier: day, representativePounds: pounds, selectedSampleDate: .now,
                selectionMethod: .morningEarliest, sampleCount: 1, samples: []
            )
        }
        let saved = [HealthWeighInDay.typed(180, on: "2026-12-20", at: .now), .typed(179, on: "2026-12-21", at: .now), health("2026-12-22", 178)]
        let merged = ContentView.mergedWeighIns(saved: saved, recent: [health("2026-12-19", 181), health("2026-12-21", 178.5)])
        XCTAssertEqual(merged.map(\.dayIdentifier), ["2026-12-19", "2026-12-20", "2026-12-21"])
        XCTAssertEqual(merged.map(\.representativePounds), [181, 180, 178.5])
    }
}
