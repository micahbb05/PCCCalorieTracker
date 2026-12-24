// Calorie Tracker 2026

import Foundation

struct CalorieChatContextProvider {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func makeContext(now: Date = Date()) -> CalorieChatContext? {
        let entriesByDay: [String: [MealEntry]] = decodeStringBackedJSON(forKey: "dailyEntryArchiveData", fallback: [:])
        let exercisesByDay: [String: [ExerciseEntry]] = decodeStringBackedJSON(forKey: "dailyExerciseArchiveData", fallback: [:])
        let calorieGoalsByDay: [String: Int] = decodeStringBackedJSON(forKey: "dailyCalorieGoalArchiveData", fallback: [:])
        let burnedByDay: [String: Int] = decodeStringBackedJSON(forKey: "dailyBurnedCalorieArchiveData", fallback: [:])
        let nutrientGoals: [String: Int] = decodeStringBackedJSON(forKey: "nutrientGoalsData", fallback: [:])
        let trackedNutrients: [String] = decodeStringBackedJSON(forKey: "trackedNutrientsData", fallback: ["g_protein"])
        let weighIns: [HealthWeighInDay] = decodeStringBackedJSON(forKey: "healthWeighInsData", fallback: [])
        let quickAdds: [QuickAddFood] = FoodLoggingService(defaults: defaults).loadQuickAddFoods()
        let weightGoalState: WeightGoalState = decodeStringBackedJSON(forKey: "weightGoalStateData", fallback: .default)

        let timeZone = TimeZone.autoupdatingCurrent
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let todayID = dayIdentifier(for: now, calendar: calendar)
        let weightByDay = Dictionary(uniqueKeysWithValues: weighIns.map { ($0.dayIdentifier, $0.representativePounds) })
        let manualBMR = min(max(defaults.integer(forKey: "manualBMRCalories").nonZeroFallback(1800), 800), 4000)
        let fixedGoal = min(max(defaults.integer(forKey: "fixedGoalCalories").nonZeroFallback(2000), 1), 6000)

        let dayIDs = Set(entriesByDay.keys)
            .union(exercisesByDay.keys)
            .union(calorieGoalsByDay.keys)
            .union(burnedByDay.keys)
            .union(weightByDay.keys)
            .union([todayID])
            .sorted()

        let days = dayIDs.compactMap { dayID -> CalorieChatContext.DayLog? in
            let foods = (entriesByDay[dayID] ?? []).sorted { $0.createdAt > $1.createdAt }
            let exercises = (exercisesByDay[dayID] ?? []).sorted { $0.createdAt > $1.createdAt }
            let weight = weightByDay[dayID]
            let hasData = !foods.isEmpty || !exercises.isEmpty || weight != nil || calorieGoalsByDay[dayID] != nil || burnedByDay[dayID] != nil
            guard hasData else { return nil }

            let caloriesIn = foods.reduce(0) { $0 + $1.calories }
            let burned = max(burnedByDay[dayID] ?? calorieGoalsByDay[dayID] ?? manualBMR, 1)
            let goal = max(calorieGoalsByDay[dayID] ?? defaultCalorieGoal(for: dayID, burned: burned, fixedGoal: fixedGoal), 1)

            return CalorieChatContext.DayLog(
                dayIdentifier: dayID,
                date: date(from: dayID, calendar: calendar),
                caloriesIn: caloriesIn,
                calorieGoal: goal,
                caloriesBurned: burned,
                netCalories: caloriesIn - burned,
                nutrientTotals: nutrientTotals(for: foods),
                weightPounds: weight,
                foods: foods.map(Self.foodLog),
                exercises: exercises.map(Self.exerciseLog)
            )
        }

        guard !days.isEmpty || !quickAdds.isEmpty || !weighIns.isEmpty else {
            return nil
        }

        // On a break the goal is what is burned, a surplus of zero.
        let isOnBreak = defaults.string(forKey: "goalTypeRaw") != "fixed"
            && BreakPlan(data: defaults.string(forKey: BreakPlan.key))?.contains(todayID) == true

        return CalorieChatContext(
            generatedAt: now,
            timeZoneIdentifier: timeZone.identifier,
            historyDayCount: days.count,
            firstDayIdentifier: days.first?.dayIdentifier,
            lastDayIdentifier: days.last?.dayIdentifier,
            goals: CalorieChatContext.GoalSnapshot(
                caloriePlanningMode: defaults.string(forKey: "caloriePlanningModeRaw") ?? CaloriePlanningMode.weightGoal.rawValue,
                goalType: isOnBreak ? "surplus" : defaults.string(forKey: "goalTypeRaw") ?? "deficit",
                currentCalorieGoal: calorieGoalsByDay[todayID] ?? fixedGoal,
                currentBurnedCalories: burnedByDay[todayID] ?? manualBMR,
                deficitCalories: defaults.integer(forKey: "deficitCalories").nonZeroFallback(500),
                surplusCalories: isOnBreak ? 0 : defaults.integer(forKey: "surplusCalories").nonZeroFallback(300),
                fixedGoalCalories: fixedGoal,
                manualBMRCalories: manualBMR,
                proteinGoalGrams: nutrientGoals["g_protein"] ?? defaults.integer(forKey: "proteinGoal").nonZeroFallback(150),
                trackedNutrientKeys: trackedNutrients,
                weightGoalState: weightGoalState
            ),
            days: days,
            weightLogs: weighIns
                .sorted { $0.dayIdentifier < $1.dayIdentifier }
                .map {
                    CalorieChatContext.WeightLog(
                        dayIdentifier: $0.dayIdentifier,
                        representativePounds: $0.representativePounds,
                        selectedSampleDate: $0.selectedSampleDate,
                        sampleCount: $0.sampleCount,
                        selectionMethod: $0.selectionMethod.rawValue
                    )
                },
            quickAddFoods: quickAdds
                .sorted { $0.lastUsedAt > $1.lastUsedAt }
                .map {
                    CalorieChatContext.QuickAddSnapshot(
                        name: $0.name,
                        calories: $0.calories,
                        nutrientValues: $0.nutrientValues,
                        servingAmount: $0.servingAmount,
                        servingUnit: $0.servingUnit,
                        lastUsedAt: $0.lastUsedAt
                    )
                }
        )
    }

    private func decodeStringBackedJSON<T: Decodable>(forKey key: String, fallback: T) -> T {
        guard let json = defaults.string(forKey: key),
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(T.self, from: data)
        else {
            return fallback
        }
        return decoded
    }

    private func defaultCalorieGoal(for dayID: String, burned: Int, fixedGoal: Int) -> Int {
        let goalType = defaults.string(forKey: "goalTypeRaw") ?? "deficit"
        if goalType == "fixed" {
            return fixedGoal
        }
        if goalType == "surplus" {
            return burned + defaults.integer(forKey: "surplusCalories").nonZeroFallback(300)
        }
        return burned - defaults.integer(forKey: "deficitCalories").nonZeroFallback(500)
    }

    private func dayIdentifier(for date: Date, calendar: Calendar) -> String {
        let start = calendar.startOfDay(for: date)
        let components = calendar.dateComponents([.year, .month, .day], from: start)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 1, components.day ?? 1)
    }

    private func date(from dayID: String, calendar: Calendar) -> Date? {
        let parts = dayID.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: parts[0], month: parts[1], day: parts[2]))
    }

    private func nutrientTotals(for foods: [MealEntry]) -> [String: Int] {
        foods.reduce(into: [:]) { partial, entry in
            for (key, value) in entry.nutrientValues {
                partial[key, default: 0] += value
            }
        }
    }

    private static func foodLog(_ entry: MealEntry) -> CalorieChatContext.FoodLog {
        CalorieChatContext.FoodLog(
            name: entry.name,
            calories: entry.calories,
            protein: entry.protein,
            nutrientValues: entry.nutrientValues,
            loggedCount: entry.loggedCount,
            servingAmount: entry.servingAmount,
            servingUnit: entry.servingUnit,
            mealGroup: entry.mealGroup.rawValue,
            createdAt: entry.createdAt
        )
    }

    private static func exerciseLog(_ entry: ExerciseEntry) -> CalorieChatContext.ExerciseLog {
        CalorieChatContext.ExerciseLog(
            name: entry.displayTitle,
            type: entry.exerciseType.rawValue,
            durationMinutes: entry.durationMinutes,
            distanceMiles: entry.distanceMiles,
            calories: entry.calories,
            reclassifiedWalkingCalories: entry.reclassifiedWalkingCalories,
            createdAt: entry.createdAt
        )
    }
}

private extension Int {
    func nonZeroFallback(_ fallback: Int) -> Int {
        self == 0 ? fallback : self
    }
}
