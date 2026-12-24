import Foundation

/// Eating a little less on some days to eat more on others.
struct SaveUpPlan: Codable, Equatable {
    nonisolated static let key = "saveUpPlanData"
    static let step = 50
    /// How far ahead a day can be picked, and how long after the last one can still cover it.
    static let furthestDay = 7
    static let mostEach = 700

    /// The days the calories are for, in order. Each gets the same.
    let days: [String]
    /// What each other day gives up, before or after.
    let saved: [String: Int]

    var total: Int { saved.values.reduce(0, +) }
    var each: Int { days.isEmpty ? 0 : total / days.count }

    /// What the plan adds to or takes off a day's goal.
    func change(on identifier: String) -> Int {
        days.contains(identifier) ? each : -(saved[identifier] ?? 0)
    }

    /// Until the last day has been eaten on and paid for.
    func isActive(on today: String) -> Bool {
        total > 0 && today <= max(days.last ?? "", saved.keys.max() ?? "")
    }

    /// The first day has come, so what it gets can't be changed any more.
    func hasBegun(on today: String) -> Bool { days.first.map { $0 <= today } ?? false }

    init(days: [String], saved: [String: Int]) {
        self.days = Set(days).sorted()
        self.saved = days.isEmpty ? [:] : saved.filter { !days.contains($0.key) && $0.value > 0 }
    }

    init?(data: String?) {
        guard let data, !data.isEmpty,
              let plan = try? JSONDecoder().decode(Self.self, from: Data(data.utf8)) else { return nil }
        self = plan
    }

    private enum CodingKeys: String, CodingKey { case day, days, saved }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Plans used to be for a single day.
        let days = try container.decodeIfPresent([String].self, forKey: .days) ?? [container.decode(String.self, forKey: .day)]
        self.init(days: days, saved: try container.decode([String: Int].self, forKey: .saved))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // A device that hasn't been updated still looks for one day.
        try container.encodeIfPresent(days.first, forKey: .day)
        try container.encode(days, forKey: .days)
        try container.encode(saved, forKey: .saved)
    }

    /// Spreads the calories over the days before the last one picked. Days after it only join when those can't cover it.
    /// Days already gone keep what they gave up.
    /// A small total uses only the last days, since a few calories a day aren't worth following.
    init(each: Int, for days: [String], from today: String, changing old: SaveUpPlan? = nil) {
        let kept = Self.kept(from: old, today: today)
        let (before, after) = Self.openDays(around: days, from: today)
        let left = each * days.count - kept.values.reduce(0, +)
        var saved = kept
        if left > 0 {
            let most = CalorieBalanceState.maximumDailyAdjustment
            let needed = (left + most - 1) / most
            let used = needed <= before.count
                ? Array(before.suffix(max(left / CalorieBalanceState.minimumDailyAdjustment, 1)))
                : before + after.prefix(needed - before.count)
            for (index, day) in used.enumerated() {
                saved[day] = left / used.count + (index < left % used.count ? 1 : 0)
            }
        }
        self.init(days: days, saved: saved)
    }

    /// What each day can get: no day gives up more than 100, and never less than was saved already.
    static func range(for days: [String], from today: String, changing old: SaveUpPlan? = nil) -> ClosedRange<Int> {
        guard !days.isEmpty else { return 0...0 }
        let kept = kept(from: old, today: today).values.reduce(0, +)
        let open = openDays(around: days, from: today)
        let possible = kept + (open.before.count + open.after.count) * CalorieBalanceState.maximumDailyAdjustment
        let most = min(possible / days.count / step * step, mostEach)
        let perDay = (kept + days.count - 1) / days.count
        let least = max((perDay + step - 1) / step * step, days.count == 1 ? 2 * step : step)
        return min(least, most)...most
    }

    private static func kept(from old: SaveUpPlan?, today: String) -> [String: Int] {
        guard let old, old.isActive(on: today) else { return [:] }
        return old.saved.filter { $0.key < today }
    }

    /// The days that can give something up: those from today to the last day picked, and the week after it.
    private static func openDays(around days: [String], from today: String) -> (before: [String], after: [String]) {
        guard let last = days.max() else { return ([], []) }
        let before = identifiers(from: today, count: 31).prefix { $0 < last }.filter { !days.contains($0) }
        return (before, Array(identifiers(from: last, count: furthestDay + 1).dropFirst()))
    }

    /// Days in a row, starting with the one given.
    static func identifiers(from first: String, count: Int) -> [String] {
        var days = [first]
        while days.count < count, let next = CalorieModelEngine.dayIdentifier(after: days[days.count - 1]) { days.append(next) }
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
