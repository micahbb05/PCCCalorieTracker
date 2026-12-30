import Foundation

/// Which kinds of workouts from Apple Health count with this app's formulas instead of Health's calories.
///
/// A change counts from the day it is made, so days that are already added up keep the calories they had.
nonisolated struct WorkoutCalorieRules: Codable, Equatable {
    static let key = "workoutCalorieRulesData"

    enum Kind: String, Codable, CaseIterable, Identifiable {
        case running, lifting, cycling, yoga, elliptical
        /// Always uses Health's number when there is one. One formula can't fit every sport.
        case other

        /// The ones to choose for.
        static let choices: [Kind] = [.running, .lifting, .cycling, .yoga, .elliptical]

        var id: Self { self }

        var title: String {
            switch self {
            case .running: "Running"
            case .lifting: "Weightlifting"
            case .cycling: "Cycling"
            case .yoga: "Yoga"
            case .elliptical: "Elliptical"
            case .other: "Everything else"
            }
        }

        /// What was always done before there was a choice.
        var original: Source { self == .running || self == .lifting ? .estimate : .health }
    }

    enum Source: String, Codable {
        case health, estimate
    }

    private struct Change: Codable, Equatable {
        let day: String
        /// By kind. One that isn't here counts as it always has.
        var sources: [String: Source]
    }

    /// Oldest first.
    private var changes: [Change] = []

    init() {}

    init?(data: String?) {
        guard let data, !data.isEmpty,
              let decoded = try? JSONDecoder().decode(Self.self, from: Data(data.utf8)) else { return nil }
        self = decoded
    }

    static func load(defaults: UserDefaults = .standard) -> Self {
        Self(data: defaults.string(forKey: key)) ?? Self()
    }

    /// The rule on a day, or the newest one.
    func source(for kind: Kind, on day: String? = nil) -> Source {
        guard kind != .other else { return .health }
        let change = day.map { day in changes.last { $0.day <= day } } ?? changes.last
        return change?.sources[kind.rawValue] ?? kind.original
    }

    mutating func set(_ source: Source, for kind: Kind, from day: String) {
        guard source != self.source(for: kind) else { return }
        var sources = changes.last?.sources ?? [:]
        sources[kind.rawValue] = source
        // Also covers a day that moved backward while traveling.
        changes.removeAll { $0.day >= day }
        changes.append(Change(day: day, sources: sources))
    }

    /// How it is set, in a word or two.
    var summary: String {
        let count = Kind.choices.count { source(for: $0) == .estimate }
        return count == 0 ? "Apple Health" : count == 1 ? "1 formula" : "\(count) formulas"
    }
}
