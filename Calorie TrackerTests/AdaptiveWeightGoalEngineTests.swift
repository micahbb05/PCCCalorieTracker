import XCTest
@testable import Calorie_Tracker

final class AdaptiveWeightGoalEngineTests: XCTestCase {
    func testInitialTDEEUsesSelectedActivityMultiplier() {
        XCTAssertEqual(
            AdaptiveWeightGoalEngine.initialTDEE(bmrCalories: 1_800, activityLevel: .moderatelyActive),
            2_790,
            accuracy: 0.001
        )
    }

    func testSuggestedCaloriesAreBelowTDEEForLoss() {
        let target = AdaptiveWeightGoalEngine.suggestedCalories(
            tdeeCalories: 2_500,
            trendWeightPounds: 200,
            requestedWeeklyChangePounds: -1,
            bmrCalories: 1_800
        )
        XCTAssertLessThan(target, 2_500)
        XCTAssertGreaterThanOrEqual(target, 1_440)
    }

    func testSuggestedCaloriesAreAboveTDEEForGain() {
        let target = AdaptiveWeightGoalEngine.suggestedCalories(
            tdeeCalories: 2_500,
            trendWeightPounds: 180,
            requestedWeeklyChangePounds: 0.5,
            bmrCalories: 1_700
        )
        XCTAssertGreaterThan(target, 2_500)
    }

    func testRobustTrendResistsSingleLargeSpike() {
        let points = (0..<21).map { day in
            AdaptiveWeightObservation(
                day: Double(day),
                weightPounds: day == 10 ? 210 : 200 - Double(day) * 0.1
            )
        }
        let trend = AdaptiveWeightGoalEngine.robustTrend(points: points)
        XCTAssertNotNil(trend)
        XCTAssertEqual(trend?.slope ?? 0, -0.1, accuracy: 0.03)
    }

    func testHistoricalDataCanProduceImmediateEstimate() {
        let dayIDs = (0..<42).map { String(format: "day-%02d", $0) }
        let intake = Dictionary(uniqueKeysWithValues: dayIDs.map { ($0, 2_000) })
        let weights = Dictionary(uniqueKeysWithValues: dayIDs.enumerated().map {
            ($0.element, 200 - Double($0.offset) * 0.08)
        })

        let result = AdaptiveWeightGoalEngine.estimateExpenditure(
            dayIDs: dayIDs,
            intakeByDay: intake,
            weightByDay: weights,
            priorTDEE: 2_400
        )

        XCTAssertNotNil(result)
        XCTAssertEqual(result?.confidence, .high)
        XCTAssertGreaterThan(result?.tdeeCalories ?? 0, 2_000)
    }

    func testRateIsClampedToSafetyLimit() {
        let normal = AdaptiveWeightGoalEngine.suggestedCalories(
            tdeeCalories: 2_600,
            trendWeightPounds: 200,
            requestedWeeklyChangePounds: -2,
            bmrCalories: 1_800
        )
        let excessive = AdaptiveWeightGoalEngine.suggestedCalories(
            tdeeCalories: 2_600,
            trendWeightPounds: 200,
            requestedWeeklyChangePounds: -10,
            bmrCalories: 1_800
        )
        XCTAssertEqual(normal, excessive)
    }
}
