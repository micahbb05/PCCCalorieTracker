import Foundation

enum CanopyFoodSuggestions {
    private struct Score {
        var weight = 0.0
        var days = 0
        var lastAge = Int.max
    }

    /// Use the archive day for backfilled meals and the log time for clock proximity.
    static func rankedNames(
        now: Date,
        calendar: Calendar,
        entriesOnDay: (Date) -> [MealEntry]
    ) -> [MealGroup: [String]] {
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: now)
        let weekend = calendar.isDateInWeekend(now)
        func minute(_ date: Date) -> Int {
            calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        }
        let currentMinute = minute(now)
        var scores: [MealGroup: [String: Score]] = [:]
        for age in 0..<42 {
            guard let day = calendar.date(byAdding: .day, value: -age, to: today) else { continue }
            let entries = entriesOnDay(day)
            guard !entries.isEmpty else { continue }

            // Halve each day's contribution every ten days. Keep context bonuses bounded.
            let decay = exp2(-Double(age) / 10)
            let sameWeekday = calendar.component(.weekday, from: day) == weekday
            let dayBonus = sameWeekday ? 0.35 : (calendar.isDateInWeekend(day) == weekend ? 0.12 : 0)
            var best: [MealGroup: [String: Double]] = [:]
            for entry in entries {
                let name = entry.name.lowercased()
                guard name != "manual entry", !name.isEmpty else { continue }
                let difference = abs(currentMinute - minute(entry.createdAt))
                let distance = min(difference, 1440 - difference)
                let timeBonus = 0.5 * max(0, 1 - Double(distance) / 240)
                let weight = decay * (1 + dayBonus + timeBonus)
                let previous = best[entry.mealGroup]?[name] ?? 0
                best[entry.mealGroup, default: [:]][name] = max(previous, weight)
            }

            // Multiple portions on one day count as one observation.
            for (meal, foods) in best {
                for (name, weight) in foods {
                    var score = scores[meal]?[name] ?? Score()
                    score.weight += weight
                    score.days += 1
                    score.lastAge = min(score.lastAge, age)
                    scores[meal, default: [:]][name] = score
                }
            }
        }
        return scores.mapValues { foods in
            foods.filter { $0.value.days >= 2 && $0.value.lastAge < 21 }
                .sorted { lhs, rhs in
                    if lhs.value.weight != rhs.value.weight { return lhs.value.weight > rhs.value.weight }
                    if lhs.value.lastAge != rhs.value.lastAge { return lhs.value.lastAge < rhs.value.lastAge }
                    return lhs.key < rhs.key
                }
                .prefix(5).map(\.key)
        }
    }
}
