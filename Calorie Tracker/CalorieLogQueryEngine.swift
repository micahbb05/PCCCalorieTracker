// Calorie Tracker 2026

import Foundation

struct CalorieLogQueryEngine {
    let context: CalorieChatContext

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: context.timeZoneIdentifier) ?? .current
        return calendar
    }

    private var sortedDays: [CalorieChatContext.DayLog] {
        context.days.sorted { $0.dayIdentifier < $1.dayIdentifier }
    }

    func overview() -> String {
        let days = sortedDays
        let loggedFoodDays = days.filter { !$0.foods.isEmpty }
        let totalCalories = loggedFoodDays.reduce(0) { $0 + $1.caloriesIn }
        let averageCalories = loggedFoodDays.isEmpty ? 0 : Int((Double(totalCalories) / Double(loggedFoodDays.count)).rounded())
        let overGoalDays = days.filter { $0.caloriesIn > $0.calorieGoal && $0.caloriesIn > 0 }.count
        let latestWeight = context.weightLogs.last?.representativePounds
        let today = dayIdentifier(context.generatedAt)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: context.generatedAt).map(dayIdentifier)

        return [
            "Current app date: \(today)",
            "Yesterday: \(yesterday ?? "unknown")",
            "Time zone: \(context.timeZoneIdentifier)",
            "History range: \(context.firstDayIdentifier ?? "unknown") to \(context.lastDayIdentifier ?? "unknown")",
            "Days with data: \(days.count)",
            "Days with food logged: \(loggedFoodDays.count)",
            "Average calories on food-logged days: \(averageCalories)",
            "Over-goal days: \(overGoalDays)",
            latestWeight.map { "Latest weight: \(format($0)) lb" } ?? "Latest weight: unavailable",
            "Quick Add foods saved: \(context.quickAddFoods.count)"
        ].joined(separator: "\n")
    }

    func mealLogs(day: String, mealGroup: String?, limit: Int = 40) -> String {
        guard let dayLog = dayLog(for: day) else {
            return "No day found for \(day). Available range: \(context.firstDayIdentifier ?? "unknown") to \(context.lastDayIdentifier ?? "unknown")."
        }

        let normalizedMeal = normalizedMealGroup(mealGroup)
        let foods = dayLog.foods
            .filter { normalizedMeal == nil || $0.mealGroup.lowercased() == normalizedMeal }
            .sorted { $0.createdAt < $1.createdAt }

        guard !foods.isEmpty else {
            let mealText = normalizedMeal.map { " for \($0)" } ?? ""
            return "No foods logged\(mealText) on \(dayLog.dayIdentifier)."
        }

        let lines = foods.prefix(max(limit, 1)).map { food in
            let serving = servingText(amount: food.servingAmount, unit: food.servingUnit)
            let protein = food.protein > 0 ? ", \(food.protein)g protein" : ""
            return "- \(food.name): \(food.calories) cal\(protein)\(serving)"
        }

        let totalCalories = foods.reduce(0) { $0 + $1.calories }
        let totalProtein = foods.reduce(0) { $0 + $1.protein }
        return """
        \(dayLog.dayIdentifier) \(normalizedMeal ?? "all meals"):
        Total: \(totalCalories) cal, \(totalProtein)g protein
        \(lines.joined(separator: "\n"))
        """
    }

    func dailySummary(day: String) -> String {
        guard let dayLog = dayLog(for: day) else {
            return "No day found for \(day)."
        }

        let nutrients = dayLog.nutrientTotals
            .sorted { $0.key < $1.key }
            .prefix(12)
            .map { "\($0.key): \($0.value)" }
            .joined(separator: ", ")

        return """
        \(dayLog.dayIdentifier):
        Calories in: \(dayLog.caloriesIn)
        Goal: \(dayLog.calorieGoal)
        Burned: \(dayLog.caloriesBurned)
        Net: \(dayLog.netCalories)
        Weight: \(dayLog.weightPounds.map { "\(format($0)) lb" } ?? "none")
        Food entries: \(dayLog.foods.count)
        Exercise entries: \(dayLog.exercises.count)
        Nutrients: \(nutrients.isEmpty ? "none" : nutrients)
        """
    }

    func calorieTrend(startDay: String?, endDay: String?, recentDays: Int?) -> String {
        let days = rangedDays(startDay: startDay, endDay: endDay, recentDays: recentDays)
        guard !days.isEmpty else { return "No calorie data found for that range." }

        let foodDays = days.filter { $0.caloriesIn > 0 }
        let averageIn = average(foodDays.map(\.caloriesIn))
        let averageGoal = average(days.map(\.calorieGoal))
        let averageBurned = average(days.map(\.caloriesBurned))
        let averageNet = average(days.map(\.netCalories))
        let overGoal = days.filter { $0.caloriesIn > $0.calorieGoal && $0.caloriesIn > 0 }.count
        let underGoal = days.filter { $0.caloriesIn < $0.calorieGoal && $0.caloriesIn > 0 }.count
        let highest = foodDays.max { $0.caloriesIn < $1.caloriesIn }
        let lowest = foodDays.min { $0.caloriesIn < $1.caloriesIn }

        return """
        Calorie trend \(days.first?.dayIdentifier ?? "?") to \(days.last?.dayIdentifier ?? "?"):
        Days in range: \(days.count), food-logged days: \(foodDays.count)
        Average intake: \(averageIn) cal
        Average goal: \(averageGoal) cal
        Average burned: \(averageBurned) cal
        Average net: \(averageNet) cal
        Over-goal days: \(overGoal)
        Under-goal days: \(underGoal)
        Highest intake: \(highest.map { "\($0.dayIdentifier) \($0.caloriesIn) cal" } ?? "none")
        Lowest nonzero intake: \(lowest.map { "\($0.dayIdentifier) \($0.caloriesIn) cal" } ?? "none")
        """
    }

    func nutrientTrend(nutrientKey: String, startDay: String?, endDay: String?, recentDays: Int?) -> String {
        let days = rangedDays(startDay: startDay, endDay: endDay, recentDays: recentDays)
        guard !days.isEmpty else { return "No nutrient data found for that range." }

        let values = days.map { ($0.dayIdentifier, $0.nutrientTotals[nutrientKey] ?? 0) }
        let nonzero = values.filter { $0.1 > 0 }
        let averageValue = average(values.map(\.1))
        let best = values.max { $0.1 < $1.1 }
        let goal = nutrientKey == "g_protein" ? context.goals.proteinGoalGrams : nil
        let hitGoal = goal.map { goal in values.filter { $0.1 >= goal }.count }

        return """
        \(nutrientKey) trend \(days.first?.dayIdentifier ?? "?") to \(days.last?.dayIdentifier ?? "?"):
        Average: \(averageValue)
        Nonzero logged days: \(nonzero.count) of \(days.count)
        Best day: \(best.map { "\($0.0) \($0.1)" } ?? "none")
        \(goal.map { "Goal: \($0), days at/above goal: \(hitGoal ?? 0)" } ?? "No saved goal for this nutrient.")
        """
    }

    func weightTrend(startDay: String?, endDay: String?, recentDays: Int?) -> String {
        let range = resolvedRange(startDay: startDay, endDay: endDay, recentDays: recentDays)
        let logs = context.weightLogs.filter { log in
            guard let start = range.start, let end = range.end else { return true }
            return log.dayIdentifier >= start && log.dayIdentifier <= end
        }
        .sorted { $0.dayIdentifier < $1.dayIdentifier }

        guard let first = logs.first, let last = logs.last else {
            return "No weigh-ins found for that range."
        }

        let change = last.representativePounds - first.representativePounds
        let days = max(dayDistance(from: first.dayIdentifier, to: last.dayIdentifier), 1)
        let weeklyRate = change / Double(days) * 7
        let minWeight = logs.min { $0.representativePounds < $1.representativePounds }
        let maxWeight = logs.max { $0.representativePounds < $1.representativePounds }

        return """
        Weight trend \(first.dayIdentifier) to \(last.dayIdentifier):
        Weigh-ins: \(logs.count)
        Start: \(format(first.representativePounds)) lb
        End: \(format(last.representativePounds)) lb
        Change: \(signed(change)) lb
        Approx weekly rate: \(signed(weeklyRate)) lb/week
        Lowest: \(minWeight.map { "\($0.dayIdentifier) \(format($0.representativePounds)) lb" } ?? "none")
        Highest: \(maxWeight.map { "\($0.dayIdentifier) \(format($0.representativePounds)) lb" } ?? "none")
        """
    }

    func exerciseTrend(startDay: String?, endDay: String?, recentDays: Int?) -> String {
        let days = rangedDays(startDay: startDay, endDay: endDay, recentDays: recentDays)
        let exercises = days.flatMap { $0.exercises }
        guard !exercises.isEmpty else { return "No exercise logs found for that range." }

        let totalCalories = exercises.reduce(0) { $0 + $1.calories }
        let totalMinutes = exercises.reduce(0) { $0 + $1.durationMinutes }
        let byType = Dictionary(grouping: exercises, by: \.type)
            .map { type, logs in
                "\(type): \(logs.count) session(s), \(logs.reduce(0) { $0 + $1.durationMinutes }) min, \(logs.reduce(0) { $0 + $1.calories }) cal"
            }
            .sorted()

        return """
        Exercise trend \(days.first?.dayIdentifier ?? "?") to \(days.last?.dayIdentifier ?? "?"):
        Sessions: \(exercises.count)
        Total minutes: \(totalMinutes)
        Exercise calories: \(totalCalories)
        \(byType.joined(separator: "\n"))
        """
    }

    func topFoods(startDay: String?, endDay: String?, recentDays: Int?, mealGroup: String?, limit: Int) -> String {
        let days = rangedDays(startDay: startDay, endDay: endDay, recentDays: recentDays)
        let normalizedMeal = normalizedMealGroup(mealGroup)
        let foods = days.flatMap(\.foods).filter { food in
            normalizedMeal == nil || food.mealGroup.lowercased() == normalizedMeal
        }
        guard !foods.isEmpty else { return "No foods found for that range." }

        struct FoodAggregate {
            var count = 0
            var calories = 0
            var protein = 0
        }

        var aggregates: [String: FoodAggregate] = [:]
        for food in foods {
            let key = food.name.lowercased()
            aggregates[key, default: FoodAggregate()].count += 1
            aggregates[key, default: FoodAggregate()].calories += food.calories
            aggregates[key, default: FoodAggregate()].protein += food.protein
        }

        let lines = aggregates
            .sorted {
                if $0.value.calories != $1.value.calories { return $0.value.calories > $1.value.calories }
                return $0.value.count > $1.value.count
            }
            .prefix(max(limit, 1))
            .map { name, aggregate in
                "- \(name): \(aggregate.calories) cal, \(aggregate.protein)g protein, \(aggregate.count) log(s)"
            }

        return """
        Top foods \(days.first?.dayIdentifier ?? "?") to \(days.last?.dayIdentifier ?? "?")\(normalizedMeal.map { " for \($0)" } ?? ""):
        \(lines.joined(separator: "\n"))
        """
    }

    func searchFoods(query: String, startDay: String?, endDay: String?, recentDays: Int?, limit: Int) -> String {
        let normalizedQuery = FoodResolutionService.normalized(query)
        let days = rangedDays(startDay: startDay, endDay: endDay, recentDays: recentDays)
        let matches = days.flatMap(\.foods)
            .filter { FoodResolutionService.normalized($0.name).contains(normalizedQuery) }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(max(limit, 1))

        guard !matches.isEmpty else { return "No logged foods matched \(query)." }
        return matches.map {
            "- \($0.name): \($0.calories) cal, \($0.mealGroup), \($0.createdAt)"
        }.joined(separator: "\n")
    }

    private func rangedDays(startDay: String?, endDay: String?, recentDays: Int?) -> [CalorieChatContext.DayLog] {
        let range = resolvedRange(startDay: startDay, endDay: endDay, recentDays: recentDays)
        return sortedDays.filter { day in
            if let start = range.start, day.dayIdentifier < start { return false }
            if let end = range.end, day.dayIdentifier > end { return false }
            return true
        }
    }

    private func resolvedRange(startDay: String?, endDay: String?, recentDays: Int?) -> (start: String?, end: String?) {
        if let recentDays, recentDays > 0 {
            let end = resolveDay(endDay) ?? context.lastDayIdentifier ?? resolveDay("today")
            let endDate = end.flatMap(date)
            let start = endDate
                .flatMap { calendar.date(byAdding: .day, value: -(recentDays - 1), to: $0) }
                .map(dayIdentifier)
            return (start, end)
        }
        return (resolveDay(startDay), resolveDay(endDay))
    }

    private func dayLog(for day: String) -> CalorieChatContext.DayLog? {
        guard let resolved = resolveDay(day) else { return nil }
        return context.days.first { $0.dayIdentifier == resolved }
    }

    private func resolveDay(_ day: String?) -> String? {
        guard let day else { return nil }
        let cleaned = day.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty else { return nil }
        if cleaned.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
            return cleaned
        }

        let base = context.generatedAt
        let offset: Int?
        switch cleaned {
        case "today": offset = 0
        case "yesterday": offset = -1
        case "tomorrow": offset = 1
        default:
            if cleaned.hasSuffix(" days ago"),
               let count = Int(cleaned.replacingOccurrences(of: " days ago", with: "")) {
                offset = -count
            } else if cleaned.hasSuffix(" day ago"),
                      let count = Int(cleaned.replacingOccurrences(of: " day ago", with: "")) {
                offset = -count
            } else {
                offset = nil
            }
        }

        guard let offset,
              let date = calendar.date(byAdding: .day, value: offset, to: base)
        else {
            return day
        }
        return dayIdentifier(date)
    }

    private func normalizedMealGroup(_ mealGroup: String?) -> String? {
        guard let mealGroup else { return nil }
        let value = mealGroup.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return value.isEmpty || value == "all" || value == "any" ? nil : value
    }

    private func date(_ dayIdentifier: String) -> Date? {
        let pieces = dayIdentifier.split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3 else { return nil }
        return calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: pieces[0], month: pieces[1], day: pieces[2]))
    }

    private func dayIdentifier(_ date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 1, components.day ?? 1)
    }

    private func dayDistance(from start: String, to end: String) -> Int {
        guard let startDate = date(start), let endDate = date(end) else { return 1 }
        return calendar.dateComponents([.day], from: startDate, to: endDate).day ?? 1
    }

    private func average(_ values: [Int]) -> Int {
        guard !values.isEmpty else { return 0 }
        return Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    private func format(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private func signed(_ value: Double) -> String {
        let formatted = format(abs(value))
        if value > 0 { return "+\(formatted)" }
        if value < 0 { return "-\(formatted)" }
        return "0.0"
    }

    private func servingText(amount: Double?, unit: String?) -> String {
        guard let amount, let unit, !unit.isEmpty else { return "" }
        return ", \(format(amount)) \(unit)"
    }
}
