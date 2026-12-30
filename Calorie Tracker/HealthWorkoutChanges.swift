import Foundation

/// Corrections to workouts from Apple Health. Health keeps the original; only this app counts them differently.
nonisolated struct HealthWorkoutChanges: Codable, Equatable {
    static let key = "healthWorkoutChangesData"

    struct Change: Codable, Equatable {
        /// Zero leaves the workout out. Nil goes back to the original, and is kept so sync can tell which came last.
        var calories: Int?
        var changedAt: Double
    }

    /// By workout id, which Health never changes.
    private(set) var byWorkout: [String: Change] = [:]

    init() {}

    init?(data: String?) {
        guard let data, !data.isEmpty,
              let decoded = try? JSONDecoder().decode(Self.self, from: Data(data.utf8)) else { return nil }
        self = decoded
    }

    static func load(defaults: UserDefaults = .standard) -> Self {
        Self(data: defaults.string(forKey: key)) ?? Self()
    }

    /// The corrected calories, zero when it isn't counted, or nil when it hasn't been changed.
    func calories(for id: UUID) -> Int? { byWorkout[id.uuidString]?.calories }

    func isCounted(_ id: UUID) -> Bool { calories(for: id) != 0 }

    mutating func set(_ calories: Int?, for id: UUID, at date: Date = Date()) {
        byWorkout[id.uuidString] = Change(calories: calories.map { max($0, 0) }, changedAt: date.timeIntervalSince1970)
    }

    /// The workouts as they count toward calories burned. One left out is gone entirely, so the steps taken
    /// during a run go back to counting as walking.
    func applied(to workouts: [ExerciseEntry]) -> [ExerciseEntry] {
        guard !byWorkout.isEmpty else { return workouts }
        return workouts.compactMap { workout in
            guard let calories = calories(for: workout.id) else { return workout }
            return calories == 0 ? nil : workout.burning(calories)
        }
    }

    /// Both copies together, with the latest change to each workout.
    static func combinedData(_ first: String?, _ second: String?) -> String? {
        guard let a = Self(data: first) else { return Self(data: second) == nil ? first : second }
        guard let b = Self(data: second) else { return first }
        var result = a
        result.byWorkout.merge(b.byWorkout) { $1.changedAt > $0.changedAt ? $1 : $0 }
        return StableJSON.string(result)
    }
}

extension ExerciseEntry {
    nonisolated func burning(_ calories: Int) -> ExerciseEntry {
        ExerciseEntry(
            id: id, exerciseType: exerciseType, customName: customName, symbolName: symbolName,
            durationMinutes: durationMinutes, distanceMiles: distanceMiles, calories: calories,
            reclassifiedWalkingCalories: reclassifiedWalkingCalories, createdAt: createdAt
        )
    }

    nonisolated func replacingWalking(_ walking: Int) -> ExerciseEntry {
        ExerciseEntry(
            id: id, exerciseType: exerciseType, customName: customName, symbolName: symbolName,
            durationMinutes: durationMinutes, distanceMiles: distanceMiles, calories: calories,
            reclassifiedWalkingCalories: walking, createdAt: createdAt
        )
    }
}
