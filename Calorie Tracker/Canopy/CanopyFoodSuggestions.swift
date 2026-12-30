import Foundation

/// Foods asked to be suggested less, separately for each meal.
struct CanopyLessSuggested {
    struct Request: Codable {
        var date: Date
        var times: Int
    }

    private static let key = "canopyLessSuggestedData"
    private(set) var requests: [String: Request] = [:]

    static func load(from defaults: UserDefaults = .standard) -> Self {
        let requests = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Request].self, from: $0) }
        return Self(requests: requests ?? [:])
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(requests), forKey: Self.key)
    }

    private func id(_ name: String, _ meal: MealGroup) -> String { "\(meal.rawValue)|\(name.lowercased())" }

    func request(for name: String, at meal: MealGroup) -> Request? { requests[id(name, meal)] }

    mutating func add(_ name: String, at meal: MealGroup, date: Date = Date()) {
        requests[id(name, meal)] = Request(date: date, times: (request(for: name, at: meal)?.times ?? 0) + 1)
    }

    mutating func remove(_ name: String, at meal: MealGroup) { requests[id(name, meal)] = nil }
}

/// Ranks what is usually eaten next, from the time and what has been eaten so far.
///
/// Every signal is counted from the person's own log, so it follows new habits as soon as they are logged.
/// Only how much each signal matters is fixed. Those weights came from replaying ten months of a real log,
/// predicting each food from what came before it. Refitting them monthly was no better.
enum CanopyFoodSuggestions {
    private enum Weight {
        static let meal = 0.082, weekday = 0.106, afterLast = 0.453, afterSitting = 0.176
        static let moment = 0.332, kind = 0.767, hoursSince = -0.856
    }

    /// Foods logged within this many hours of each other are one sitting.
    private static let sittingHours = 1.5
    /// How long one food can lead to the next.
    private static let followHours = 4.0
    private static let count = 5
    private static let historyDays = 180

    /// Names given to a whole photo or a quick entry. They say when something was eaten, but not what.
    private static let placeholders: Set<String> = [
        "breakfast", "lunch", "dinner", "brunch", "snack", "meal", "food", "total", "test", "ingredient",
        "manual entry", "unnamed food", "unnamed recipe", "nutrition facts scan", "listed macros", "meal summary",
    ]

    static func isPlaceholder(_ name: String) -> Bool {
        placeholders.contains(name) || name.hasPrefix("updated total") || name.hasSuffix("nutrition facts")
    }

    /// Names the app or AI gives a food it couldn't name. Unlike "Lunch", nobody types these.
    private static let stockNames: Set<String> = [
        "nutrition facts scan", "nutrition facts", "listed macros", "manual entry", "unnamed food",
    ]

    static func isStockName(_ name: String) -> Bool {
        stockNames.contains(name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private struct Event {
        var food: Int
        var time: Double // days
        var hour: Double
        var weekday: Int
        var day: Date
        var meal: MealGroup
        var calories: Double
        /// False when added to another day, so its time says nothing.
        var isLive: Bool
        var context = Context()
    }

    /// What had been eaten before a moment.
    private struct Context {
        var gap = 48.0 // hours
        var sittingCalories = 0.0
        var dayCalories = 0.0
        /// The event before this one, if recent enough to have led to it.
        var previous: Int?
    }

    /// - Parameters:
    ///   - entriesByDay: The log, by start of day.
    ///   - currentMeal: The meal offered for `now`. Any other meal only offers foods logged for it before.
    ///   - kind: Meal, snack or dessert.
    static func rankedNames(
        now: Date,
        calendar: Calendar,
        currentMeal: MealGroup,
        entriesByDay: [Date: [MealEntry]],
        less: CanopyLessSuggested = CanopyLessSuggested(),
        kind: (MealEntry) -> QuickAddSectionClassifier.Section
    ) -> [MealGroup: [String]] {
        var ids: [String: Int] = [:]
        var names: [String] = []
        var kinds: [Int] = []
        let sections = QuickAddSectionClassifier.Section.allCases
        // Older days weigh little, and leaving them out keeps this quick however long the log gets.
        let oldest = calendar.date(byAdding: .day, value: -historyDays, to: now) ?? .distantPast
        let logged = entriesByDay
            .flatMap { day, entries in entries.map { (day: day, entry: $0) } }
            .filter { $0.entry.createdAt <= now && $0.day <= now && $0.day > oldest }
            .enumerated()
            .sorted { ($0.element.entry.createdAt, $0.offset) < ($1.element.entry.createdAt, $1.offset) }
            .map(\.element)
        guard !logged.isEmpty else { return [:] }

        func hour(_ date: Date) -> Double {
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
        }

        var events: [Event] = []
        events.reserveCapacity(logged.count)
        // Newest first, so a food's kind comes from its latest version.
        for (_, entry) in logged.reversed() where ids[entry.name.lowercased()] == nil {
            ids[entry.name.lowercased()] = names.count
            names.append(entry.name.lowercased())
            kinds.append(sections.firstIndex(of: kind(entry)) ?? 0)
        }
        for (day, entry) in logged {
            let loggedDay = calendar.startOfDay(for: entry.createdAt)
            events.append(Event(
                food: ids[entry.name.lowercased()]!,
                time: entry.createdAt.timeIntervalSince1970 / 86_400,
                hour: hour(entry.createdAt),
                weekday: calendar.component(.weekday, from: entry.createdAt),
                day: loggedDay,
                meal: entry.mealGroup,
                calories: Double(max(entry.calories, 1)),
                isLive: loggedDay == day
            ))
        }

        // What had been eaten before each event, and before now.
        let time = now.timeIntervalSince1970 / 86_400
        let today = calendar.startOfDay(for: now)
        var context = Context()
        do {
            var last: Int?
            var sitting = 0.0
            var eatenDay = Date.distantPast
            var eaten = 0.0
            func before(_ time: Double, _ day: Date) -> Context {
                guard let last else { return Context() }
                let gap = min((time - events[last].time) * 24, 48)
                return Context(
                    gap: gap,
                    sittingCalories: gap < sittingHours ? sitting : 0,
                    dayCalories: day == eatenDay ? eaten : 0,
                    previous: gap < followHours ? last : nil
                )
            }
            for index in events.indices {
                let event = events[index]
                events[index].context = before(event.time, event.day)
                guard event.isLive else { continue }
                sitting = events[index].context.sittingCalories + event.calories
                eaten = events[index].context.dayCalories + event.calories
                eatenDay = event.day
                last = index
            }
            context = before(time, today)
        }

        func kindBefore(_ context: Context) -> Int { context.previous.map { kinds[events[$0].food] } ?? -1 }
        let nowHour = hour(now)
        let nowWeekday = calendar.component(.weekday, from: now)
        let nowKind = kindBefore(context)
        let zeros = [Double](repeating: 0, count: names.count)

        var weekday = zeros, moment = zeros, steady = zeros, afterLast = zeros, afterSitting = zeros
        var byMeal: [MealGroup: [Double]] = [:]
        var lastTime = [Double](repeating: -.infinity, count: names.count)
        var days = [Set<Date>](repeating: [], count: names.count)
        var daysByMeal: [MealGroup: [Int: Set<Date>]] = [:]
        var logs = [Int](repeating: 0, count: names.count)
        var kindNow = [Double](repeating: 0.3, count: sections.count)
        var kindUsual = [Double](repeating: 1, count: sections.count)
        var eatenToday = Set<Int>(), eatenThisSitting = Set<Int>(), leading = Set<Int>()

        for (index, event) in events.enumerated() {
            let food = event.food
            let age = time - event.time
            lastTime[food] = event.time
            days[food].insert(event.day)
            daysByMeal[event.meal, default: [:]][food, default: []].insert(event.day)
            logs[food] += 1
            if event.day == today { eatenToday.insert(food) }
            byMeal[event.meal, default: zeros][food] += exp2(-age / 30)
            guard event.isLive else { continue }
            if age * 24 < sittingHours { eatenThisSitting.insert(food) }
            if age * 24 < followHours, index >= events.count - 12 { leading.insert(food) }

            let apart = abs(event.hour - nowHour)
            let hours = min(apart, 24 - apart)
            let slow = exp2(-age / 60)
            steady[food] += slow
            if event.weekday == nowWeekday { weekday[food] += slow * exp(-hours * hours / 8) }

            // How alike that moment was to this one: the clock, the time since eating, how much was eaten and what kind.
            func distance(_ a: Double, _ b: Double, _ floor: Double, _ width: Double) -> Double {
                let ratio = log((a + floor) / (b + floor)) / width
                return ratio * ratio / 2
            }
            let past = event.context
            let likeness = exp(
                -hours * hours / 2.88
                    - distance(past.gap, context.gap, 0.1, 0.8)
                    - distance(past.sittingCalories, context.sittingCalories, 60, 0.7)
                    - distance(past.dayCalories, context.dayCalories, 200, 0.7)
            ) * (kindBefore(past) == nowKind ? 1 : 0.4) * exp2(-age / 90)
            moment[food] += likeness
            kindNow[kinds[food]] += likeness
            kindUsual[kinds[food]] += exp2(-age / 90)
        }

        // What came next the other times.
        if let previous = context.previous {
            let lead = events[previous].food
            for (index, event) in events.enumerated() where event.isLive {
                let slow = exp2(-(time - event.time) / 60)
                if let before = event.context.previous, events[before].food == lead {
                    afterLast[event.food] += slow / (steady[lead] + 1)
                }
                guard leading.contains(event.food) else { continue }
                for next in events[(index + 1)...].prefix(6)
                where next.isLive && next.food != event.food && (next.time - event.time) * 24 < followHours {
                    afterSitting[next.food] += exp2(-(time - next.time) / 60) / (steady[event.food] + 1)
                }
            }
        }

        let kindNowTotal = kindNow.reduce(0, +), kindUsualTotal = kindUsual.reduce(0, +)
        let shared = names.indices.map { food -> Double in
            let kind = kinds[food]
            let hoursSince = min(max((time - lastTime[food]) * 24, 0.05), 3600)
            var score = Weight.weekday * log(weekday[food] + 0.05)
            score += Weight.afterLast * log(afterLast[food] + 0.01) + Weight.afterSitting * log(afterSitting[food] + 0.01)
            score += Weight.moment * log(moment[food] + 0.02)
            score += Weight.kind * log(kindNow[kind] / kindNowTotal / (kindUsual[kind] / kindUsualTotal))
            return score + Weight.hoursSince * log(hoursSince)
        }
        let known = names.indices.filter { food in
            days[food].count >= 2 && time - lastTime[food] < 150 && !isPlaceholder(names[food])
                && !eatenThisSitting.contains(food)
        }

        var result: [MealGroup: [String]] = [:]
        for meal in MealGroup.allCases {
            let mealCounts = byMeal[meal] ?? zeros
            var scored: [(food: Int, score: Double)] = []
            for food in known {
                var score = shared[food] + Weight.meal * log(mealCounts[food] + 0.05)
                let request = less.request(for: names[food], at: meal)
                if meal != currentMeal || request != nil {
                    // Asked for less of it: only what is eaten on later days can bring it back.
                    let since = request?.date ?? .distantPast
                    let mealDays = daysByMeal[meal]?[food]?.filter { $0 > since } ?? []
                    guard mealDays.count >= 2 + 2 * (request?.times ?? 0) else { continue }
                    score -= 0.7 * Double(request?.times ?? 0)
                }
                scored.append((food, score))
            }
            scored.sort { ($1.score, names[$0.food]) < ($0.score, names[$1.food]) }

            // One place at most for something already eaten today, and only if it is often had again.
            let again = scored.first { food, _ in
                eatenToday.contains(food) && (Double(logs[food] - days[food].count) + 0.3) / Double(logs[food] + 1) >= 0.15
            }
            var foods = scored.filter { !eatenToday.contains($0.food) }.prefix(again == nil ? count : count - 1).map(\.food)
            if let again { foods.append(again.food) }
            if !foods.isEmpty { result[meal] = foods.map { names[$0] } }
        }
        return result
    }
}

/// Meal, snack or dessert, worked out once per food because classifying a long log takes a moment.
@MainActor
enum CanopyFoodKinds {
    private static var known: [String: QuickAddSectionClassifier.Section] = [:]

    static func kind(of entry: MealEntry) -> QuickAddSectionClassifier.Section {
        let name = entry.name.lowercased()
        if let kind = known[name] { return kind }
        let kind = QuickAddSectionClassifier.shared.classify(QuickAddFood(
            id: entry.id, name: entry.name, calories: entry.calories, nutrientValues: entry.nutrientValues,
            servingAmount: entry.servingAmount ?? 1, servingUnit: entry.servingUnit ?? "serving", createdAt: entry.createdAt
        ))
        known[name] = kind
        return kind
    }
}
