import Foundation

/// The nutrient goals used before, so changing one doesn't change how earlier days are judged.
nonisolated struct NutrientGoalHistory: Equatable {
    static let key = "nutrientGoalHistoryData"

    /// For each nutrient, the last day a goal was used and that goal. Zero means there was no goal until then.
    private(set) var past: [String: [String: Int]] = [:]

    init() {}

    init(data: String?) {
        past = data.flatMap { try? JSONDecoder().decode([String: [String: Int]].self, from: Data($0.utf8)) } ?? [:]
    }

    var data: String? { StableJSON.string(past) }

    /// Keeps what the goals were through `yesterday`. Later changes on the same day don't count: those goals were
    /// never used for a whole day.
    mutating func record(from old: [String: Int], to new: [String: Int], yesterday: String) {
        for (nutrient, goal) in new where old[nutrient] != goal && past[nutrient]?[yesterday] == nil {
            past[nutrient, default: [:]][yesterday] = old[nutrient] ?? 0
        }
    }

    /// Nil when the goal in use now is the one that applied.
    func goal(for nutrient: String, on day: String) -> Int? {
        past[nutrient]?.filter { $0.key >= day && $0.value > 0 }.min { $0.key < $1.key }?.value
    }

    /// Everything in either copy. `first` wins where they differ.
    static func combinedData(_ first: String?, _ second: String?) -> String? {
        var all = NutrientGoalHistory(data: first)
        all.past.merge(NutrientGoalHistory(data: second).past) { mine, theirs in mine.merging(theirs) { mine, _ in mine } }
        return all.past.isEmpty ? nil : all.data
    }
}
