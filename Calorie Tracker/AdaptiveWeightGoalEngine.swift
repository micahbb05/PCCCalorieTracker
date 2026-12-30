import Foundation

/// The goal that is the same every day: what someone burns on an average day, and the calories that change their
/// weight at the pace they picked. `LearnedBurnEngine.steady` works out the burn.
enum AdaptiveWeightGoalEngine {
    static let maximumWeeklyChangePounds = 2.0

    static func initialTDEE(bmrCalories: Int, activityLevel: TDEEActivityLevel) -> Double {
        max(Double(bmrCalories) * activityLevel.multiplier, 1)
    }

    static func suggestedCalories(
        tdeeCalories: Double,
        requestedWeeklyChangePounds: Double,
        bmrCalories: Int
    ) -> Int {
        let limit = maximumWeeklyChangePounds
        let weeklyPounds = min(max(requestedWeeklyChangePounds, -limit), limit)
        let rawTarget = tdeeCalories + WeightPace.calories(forPounds: weeklyPounds)

        // Avoid very-low-energy prescriptions. This is a product safety guard, not
        // a diagnosis or a substitute for clinician-supervised nutrition therapy.
        let minimumTarget = max(1_200.0, Double(bmrCalories) * 0.80)
        let maximumTarget = max(tdeeCalories + 1_000, minimumTarget)
        return Int(min(max(rawTarget, minimumTarget), maximumTarget).rounded())
    }

    // MARK: - When the goal moves

    /// Days with food before the burn settles. Until then it moves daily, since it is still finding the right number.
    static let settlingDays = 28
    private static let daysBetweenMoves = 7
    /// Closer than this isn't worth changing someone's goal for.
    private static let smallestMove = 25.0
    /// So one odd week can't move it far.
    private static let largestMove = 100.0

    /// The burn to use today. Once settled it moves at most once a week, and only when it is off by enough to matter.
    /// - Parameter held: What is in use. Nil when that is only a starting guess.
    /// - Parameter movedOn: The last day it moved. Nil when what is in use came from an earlier version's estimate.
    static func burn(
        learned: Double, held: Double?, movedOn: String?, foodDays: Int, today: String
    ) -> (calories: Double, movedOn: String) {
        guard let held else { return (learned, today) }
        if let movedOn {
            if foodDays < settlingDays { return (learned, today) }
            let next = CalorieModelEngine.date(fromDayIdentifier: movedOn).flatMap {
                CalorieModelEngine.calendar.date(byAdding: .day, value: daysBetweenMoves, to: $0)
            }.map { CalorieModelEngine.dayIdentifier(for: $0) }
            guard next.map({ $0 <= today }) ?? true, abs(learned - held) >= smallestMove else { return (held, movedOn) }
        }
        return (min(max(learned, held - largestMove), held + largestMove), today)
    }
}

/// How fast weight changes, said two ways.
enum WeightPace {
    static func calories(forPounds pounds: Double) -> Double { pounds * LearnedBurnEngine.caloriesPerPound / 7 }
    static func pounds(forCalories calories: Double) -> Double { calories * 7 / LearnedBurnEngine.caloriesPerPound }

    enum Unit: String { case pounds, calories }
}

extension TDEEActivityLevel {
    /// The closest level to what recent days in Apple Health say. Nil without a week of them.
    static func matching(_ days: [(resting: Int, activity: Int)]) -> TDEEActivityLevel? {
        guard days.count >= 7 else { return nil }
        let resting = max(days.reduce(0) { $0 + $1.resting } / days.count, 1)
        let activity = days.reduce(0) { $0 + $1.activity } / days.count
        let burned = LearnedBurnEngine.startingAdjustment(resting: resting).burned(formula: resting + activity, resting: resting)
        let share = Double(burned) / Double(resting)
        return allCases.min { abs($0.multiplier - share) < abs($1.multiplier - share) }
    }
}
