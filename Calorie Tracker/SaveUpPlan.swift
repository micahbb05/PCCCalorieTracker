import Foundation

/// Eating a little less for some days to eat more on one of them.
struct SaveUpPlan: Codable, Equatable {
    nonisolated static let key = "saveUpPlanData"
    static let step = 50
    static let furthestDay = 7

    /// The day the calories are for.
    let day: String
    /// What each day before it gives up.
    let saved: [String: Int]

    var total: Int { saved.values.reduce(0, +) }

    /// What the plan adds to or takes off a day's goal.
    func change(on identifier: String) -> Int {
        identifier == day ? total : -(saved[identifier] ?? 0)
    }

    func isActive(on today: String) -> Bool { today <= day && total > 0 }

    init(day: String, saved: [String: Int]) {
        self.day = day
        self.saved = saved.filter { $0.key < day && $0.value > 0 }
    }

    init?(data: String?) {
        guard let data, !data.isEmpty,
              let plan = try? JSONDecoder().decode(Self.self, from: Data(data.utf8)) else { return nil }
        self = plan
    }

    /// Spreads a total over the days left before `day`. Days already gone keep what they gave up.
    /// A small total uses only the last days, since a few calories a day aren't worth following.
    init(total: Int, for day: String, from today: String, changing old: SaveUpPlan? = nil) {
        let kept = Self.kept(from: old, today: today)
        let days = Self.days(from: today, to: day)
        let left = total - kept.values.reduce(0, +)
        var saved = kept
        if left > 0, !days.isEmpty {
            let count = min(max(left / CalorieBalanceState.minimumDailyAdjustment, 1), days.count)
            for (index, day) in days.suffix(count).enumerated() {
                saved[day] = left / count + (index < left % count ? 1 : 0)
            }
        }
        self.init(day: day, saved: saved)
    }

    /// What can be saved by `day`: at most 100 calories a day, and never less than was saved already.
    static func range(for day: String, from today: String, changing old: SaveUpPlan? = nil) -> ClosedRange<Int> {
        let kept = kept(from: old, today: today).values.reduce(0, +)
        let most = (kept + days(from: today, to: day).count * CalorieBalanceState.maximumDailyAdjustment) / step * step
        let least = max((kept + step - 1) / step * step, 2 * step)
        return min(least, most)...most
    }

    private static func kept(from old: SaveUpPlan?, today: String) -> [String: Int] {
        guard let old, old.isActive(on: today) else { return [:] }
        return old.saved.filter { $0.key < today }
    }

    /// The days that can give something up: today until the day before.
    static func days(from today: String, to day: String) -> [String] {
        var days: [String] = []
        var next = today
        while next < day, days.count < 31 {
            days.append(next)
            guard let following = CalorieModelEngine.dayIdentifier(after: next) else { break }
            next = following
        }
        return days
    }
}

/// The days of the week with their own goal, kept as one number: a bit for each day, Sunday first.
enum GoalDays {
    nonisolated static let key = "differentGoalDays"
    nonisolated static let weekend = 0b1000001
    nonisolated static let everyDay = 0b1111111

    /// - Parameter weekday: 1 for Sunday to 7 for Saturday, as Calendar counts them.
    static func contains(_ days: Int, _ weekday: Int) -> Bool { days >> (weekday - 1) & 1 == 1 }

    static func toggled(_ days: Int, _ weekday: Int) -> Int { (days ^ 1 << (weekday - 1)) & everyDay }

    static func count(_ days: Int) -> Int { (days & everyDay).nonzeroBitCount }

    /// "Weekends", "Weekdays", "Friday" or "Tue, Thu", starting from the calendar's first weekday.
    static func title(_ days: Int, calendar: Calendar) -> String {
        switch days & everyDay {
        case weekend: return "Weekends"
        case everyDay & ~weekend: return "Weekdays"
        case everyDay: return "Every day"
        case 0: return "No days"
        default:
            let chosen = weekdays(calendar).filter { contains(days, $0) }
            return chosen.count == 1
                ? calendar.weekdaySymbols[chosen[0] - 1]
                : chosen.map { calendar.shortWeekdaySymbols[$0 - 1] }.formatted(.list(type: .and, width: .narrow))
        }
    }

    /// Every weekday, starting from the calendar's first.
    static func weekdays(_ calendar: Calendar) -> [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }
}
