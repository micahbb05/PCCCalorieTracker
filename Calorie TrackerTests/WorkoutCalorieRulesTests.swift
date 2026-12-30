import HealthKit
import XCTest
@testable import Calorie_Tracker

@MainActor
final class WorkoutCalorieRulesTests: XCTestCase {
    private let profile = BMRProfile(age: 30, sex: .male, heightFeet: 5, heightInches: 10, weightPounds: 170)
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private func workout(_ activity: HKWorkoutActivityType, calories: Double?, minutes: Double = 60, miles: Double? = nil) -> HKWorkout {
        HKWorkout(
            activityType: activity, start: start, end: start.addingTimeInterval(minutes * 60), duration: minutes * 60,
            totalEnergyBurned: calories.map { HKQuantity(unit: .kilocalorie(), doubleValue: $0) },
            totalDistance: miles.map { HKQuantity(unit: .mile(), doubleValue: $0) }, metadata: nil
        )
    }

    private func counted(_ workout: HKWorkout, _ rules: WorkoutCalorieRules) -> Int {
        HealthKitWorkoutMapper.makeExerciseEntry(from: workout, profile: profile, rules: rules).calories
    }

    func testNothingChangesUntilAChoiceIsMade() {
        let rules = WorkoutCalorieRules()
        XCTAssertEqual(counted(workout(.running, calories: 342, miles: 3.1), rules), 385)
        XCTAssertEqual(counted(workout(.traditionalStrengthTraining, calories: 228), rules), 154)
        XCTAssertEqual(counted(workout(.cycling, calories: 288), rules), 288)
        XCTAssertEqual(counted(workout(.basketball, calories: 500), rules), 500)
        XCTAssertEqual(rules.summary, "2 formulas")
    }

    func testEachKindFollowsItsOwnChoice() {
        var rules = WorkoutCalorieRules()
        let day = CalorieModelEngine.dayIdentifier(for: start)
        rules.set(.health, for: .running, from: day)
        XCTAssertEqual(counted(workout(.running, calories: 342, miles: 3.1), rules), 342)
        XCTAssertEqual(counted(workout(.functionalStrengthTraining, calories: 228), rules), 154)
        rules.set(.health, for: .lifting, from: day)
        XCTAssertEqual(counted(workout(.functionalStrengthTraining, calories: 228), rules), 228)
        XCTAssertEqual(rules.summary, "Apple Health")
        rules.set(.estimate, for: .cycling, from: day)
        XCTAssertNotEqual(counted(workout(.cycling, calories: 288), rules), 288)
        // Without a number in Health, the estimate is all there is.
        XCTAssertEqual(counted(workout(.traditionalStrengthTraining, calories: nil), rules), 154)
    }

    func testFinishedDaysKeepTheRuleTheyHad() throws {
        var rules = WorkoutCalorieRules()
        rules.set(.health, for: .running, from: "2026-12-29")
        rules.set(.health, for: .lifting, from: "2027-01-05")
        XCTAssertEqual(rules.source(for: .running, on: "2026-12-28"), .estimate)
        XCTAssertEqual(rules.source(for: .running, on: "2026-12-29"), .health)
        XCTAssertEqual(rules.source(for: .lifting, on: "2027-01-04"), .estimate)
        XCTAssertEqual(rules.source(for: .lifting, on: "2027-01-05"), .health)
        XCTAssertEqual(rules.source(for: .running), .health)
        let data = try XCTUnwrap(StableJSON.string(rules))
        XCTAssertEqual(WorkoutCalorieRules(data: data), rules)
        XCTAssertTrue(LogBackup.textKeys.contains(WorkoutCalorieRules.key))
    }

    func testYogaAndEllipticalHaveTheirOwnFormulas() {
        var rules = WorkoutCalorieRules()
        let day = CalorieModelEngine.dayIdentifier(for: start)
        XCTAssertEqual(counted(workout(.yoga, calories: 180), rules), 180)
        XCTAssertEqual(counted(workout(.elliptical, calories: 400), rules), 400)
        rules.set(.estimate, for: .yoga, from: day)
        rules.set(.estimate, for: .elliptical, from: day)
        XCTAssertEqual(counted(workout(.yoga, calories: 180), rules), 100)
        XCTAssertEqual(counted(workout(.elliptical, calories: 400), rules), 308)
        // Other sports can't be switched away from Health.
        rules.set(.estimate, for: .other, from: day)
        XCTAssertEqual(counted(workout(.basketball, calories: 500), rules), 500)
    }

    func testStepsDuringAnyWorkoutCountOnce() {
        func burned(calories: Int, walking: Int) -> Int {
            let entry = ExerciseEntry(
                id: UUID(), exerciseType: .weightLifting, durationMinutes: 60, distanceMiles: nil,
                calories: calories, reclassifiedWalkingCalories: walking, createdAt: start
            )
            return CalorieModelEngine.burned(bmr: 1800, stepCalories: 300, exercises: [entry], profile: profile, adjustment: .none)
        }
        XCTAssertEqual(burned(calories: 200, walking: 50), 1800 + 250 + 200)
        // A workout never lowers the day.
        XCTAssertEqual(burned(calories: 20, walking: 50), 1800 + 300)
    }

    func testMilesStepThroughWholeNumbers() {
        let miles = CanopyUnit("mi")
        XCTAssertEqual(miles.nextAmount(after: 0.1), 0.5)
        XCTAssertEqual(miles.nextAmount(after: 0.5), 1)
        XCTAssertEqual(miles.nextAmount(after: 1), 1.5)
        XCTAssertEqual(CanopyUnit("min").nextAmount(after: 1), 5)
    }
}
