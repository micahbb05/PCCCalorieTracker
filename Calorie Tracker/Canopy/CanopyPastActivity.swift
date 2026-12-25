import HealthKit
import SwiftUI

/// What Health has for a finished day: its steps, and its workouts before any corrections.
struct CanopyDayActivity: Equatable {
    var steps: Int
    var distanceMeters: Double
    var workouts: [ExerciseEntry]

    /// Health answers the same way when it has nothing and when it isn't allowed to say.
    var isEmpty: Bool { steps == 0 && workouts.isEmpty }
}

/// A finished day's calories burned, split into parts that add up to the total saved for it.
struct CanopyDayBurn: Equatable {
    let total: Int
    let resting: Int
    /// Walking, or all activity that isn't listed when Health can't say what it was.
    let walking: Int
    let exercise: Int
    let adjustment: Int

    /// - Parameters:
    ///   - resting: What resting burns now, for days that didn't keep it.
    ///   - tracked: The day's own resting and activity calories.
    ///   - offset: The smart adjustment saved with the day.
    ///   - walking: Worked out from Health's steps. Nil when they can't be read.
    init(total: Int, resting: Int, tracked: AdjustmentLedger.Day?, offset: Int, exercise: Int, walking: Int?) {
        var rest = resting
        let other: Int
        if let tracked {
            rest = tracked.resting
            other = max(tracked.activity - exercise, 0)
        } else {
            other = walking ?? max(total - offset - resting - exercise, 0)
            // Weight and age were different then, so rest is what the other parts leave when that's close.
            let left = total - offset - exercise - other
            if abs(left - resting) * 100 <= resting * 15 { rest = left }
        }
        let gap = total - rest - other - exercise
        // Working back from a rounded total can be a calorie off.
        if abs(gap) <= 2 { rest += gap }
        self.total = total
        self.resting = rest
        self.walking = other
        self.exercise = exercise
        adjustment = abs(gap) <= 2 ? 0 : gap
    }

    /// "500 below", or nil when the goal didn't follow what was burned.
    static func goalText(goal: Int, burned: Int, goalType: ContentView.GoalType) -> String? {
        guard goalType != .fixed else { return nil }
        if goal == burned { return "the same" }
        return "\(abs(goal - burned).formatted()) \(goal < burned ? "below" : "above")"
    }
}

extension ContentView {
    /// Reads a finished day from Health. What was read before stays when Health can't be read right now.
    func loadCanopyActivity(on day: String) async {
        guard day != todayDayIdentifier, HKHealthStore.isHealthDataAvailable(),
              let interval = CalorieModelEngine.interval(ofDay: day) else { return }
        let store = HKHealthStore()
        let metrics = await HealthKitStepMetricsLogic.fetchStepMetrics(in: interval, healthStore: store)
        if let error = metrics.stepError, HealthKitReader.isTemporarilyUnavailable(error) { return }
        guard let workouts = try? await HealthKitReader.workouts(in: interval, profile: canopyProfile(on: day), store: store),
              !Task.isCancelled else { return }
        let activity = CanopyDayActivity(steps: metrics.steps, distanceMeters: metrics.distanceMeters, workouts: workouts)
        guard canopy.dayActivity[day] != activity else { return }
        withAnimation(.snappy) { canopy.dayActivity[day] = activity }
    }

    /// The body details with the last weight known by that day, as the app counted it then.
    private func canopyProfile(on day: String) -> BMRProfile? {
        var profile = resolvedBMRProfile
        let known = healthWeighIns.filter { $0.dayIdentifier <= day }.max { $0.dayIdentifier < $1.dayIdentifier }
        if let known { profile?.weightPounds = Int(known.representativePounds.rounded()) }
        return profile
    }

    /// Nil for a day without a saved total.
    func canopyDayBurn(on day: String) -> CanopyDayBurn? {
        guard let total = dailyBurnedCalorieArchive[day] else { return nil }
        let activity = canopy.dayActivity[day].flatMap { $0.isEmpty ? nil : $0 }
        let counted = exercises(forDayIdentifier: day) + healthWorkoutChanges.applied(to: activity?.workouts ?? [])
        let walking = activity.map { activity in
            let profile = canopyProfile(on: day)
            let steps = CalorieModelEngine.stepCalories(
                steps: activity.steps, distanceMeters: activity.distanceMeters, profile: profile
            )
            return max(steps - CalorieModelEngine.reclassifiedWalkingCalories(
                exercises: counted, stepCalories: steps, profile: profile
            ), 0)
        }
        return CanopyDayBurn(
            total: max(total, 1), resting: resolvedBMRCalories, tracked: adjustmentLedger.days[day],
            offset: dailyCalibrationOffsetArchive[day] ?? 0, exercise: counted.reduce(0) { $0 + $1.calories }, walking: walking
        )
    }

    /// The row under a past day's activity, which opens where its total came from.
    @ViewBuilder
    func canopyDayBurnRow(on day: String) -> some View {
        if let burn = canopyDayBurn(on: day) {
            let goal = calorieGoalForDay(day)
            let relation = CanopyDayBurn.goalText(goal: goal, burned: burn.total, goalType: goalTypeForDay(day))
            Button { canopy.sheet = .burned(day) } label: {
                CanopyRow(
                    "Burned", subtitle: "Your goal was \(relation ?? goal.formatted())",
                    value: burn.total.formatted(), symbol: "flame", showsChevron: true
                )
            }
            .canopyTap(.plain)
            .accessibilityHint("Shows where the calories burned came from")
        }
    }

    /// A finished day's version of the page for calories burned today.
    @ViewBuilder
    func canopyBurned(on day: String) -> some View {
        if let burn = canopyDayBurn(on: day) {
            let activity = canopy.dayActivity[day].flatMap { $0.isEmpty ? nil : $0 }
            let workouts = exercises(forDayIdentifier: day) + healthWorkoutChanges.applied(to: activity?.workouts ?? [])
            let goal = calorieGoalForDay(day)
            let relation = CanopyDayBurn.goalText(goal: goal, burned: burn.total, goalType: goalTypeForDay(day))
            CanopyScreen(
                title: "Calories you burned",
                subtitle: date(fromCentralDayIdentifier: day)?.formatted(.dateTime.weekday(.wide).month(.wide).day())
            ) {
                CanopyBurnArc(
                    parts: [(burn.resting, Canopy.burnRest), (burn.walking, Canopy.arc), (burn.exercise, .white)],
                    value: burn.total, caption: "calories"
                )
            } rows: {
                CanopyRow("At rest", subtitle: "All day", value: burn.resting.formatted(), symbol: "moon")
                if activity != nil || burn.walking > 0 {
                    CanopyRow(
                        activity == nil ? "Activity" : "Walking",
                        subtitle: activity.flatMap { $0.steps > 0 ? "\($0.steps.formatted()) steps" : nil },
                        value: burn.walking.formatted(), symbol: "figure.walk"
                    )
                }
                CanopyRow(
                    "Exercise", subtitle: canopyExerciseDetail(workouts),
                    value: burn.exercise.formatted(), symbol: "dumbbell"
                )
                if burn.adjustment != 0 {
                    CanopyRow(
                        dailyCalibrationOffsetArchive[day] ?? 0 == 0 ? "Adjustment" : "Smart adjustment",
                        value: "\(burn.adjustment < 0 ? "−" : "+")\(abs(burn.adjustment).formatted())",
                        symbol: "slider.horizontal.3"
                    )
                }
                CanopyRow(
                    "Goal", subtitle: relation.map { $0 == "the same" ? "The same as burned" : "\($0) burned" },
                    value: goal.formatted(), symbol: "target"
                )
            }
        }
    }
}
