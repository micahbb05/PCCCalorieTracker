import Foundation

/// Everything the user has logged and set, exactly as saved. It's part of every export, and can be restored.
nonisolated struct LogBackup: Codable, Equatable {
    var texts: [String: String] = [:]
    var numbers: [String: Int] = [:]
    var switches: [String: Bool] = [:]

    // Left out on purpose: menus (downloaded again) and anything that identifies this device or its sync.
    static let textKeys = [
        DayArchive.foodKey, DayArchive.exerciseKey, "mealEntriesData",
        "dailyCalorieGoalArchiveData", "dailyBurnedCalorieArchiveData", "dailyCalibrationOffsetArchiveData",
        "dailyGoalTypeArchiveData", "quickAddFoodsData", "recipesData", "healthWeighInsData", "adjustmentLedgerData",
        "calibrationStateData", "weightGoalStateData", "calorieBalanceStateData", "trackedNutrientsData",
        "nutrientGoalsData", NutrientGoalHistory.key, SaveUpPlan.key, BreakPlan.key, HealthWorkoutChanges.key, WorkoutCalorieRules.key,
        "syncMarksData", "lastCentralDayIdentifier", "goalTypeRaw", "caloriePlanningModeRaw",
        "bmrSourceRaw", "manualProfileSexRaw", "selectedAppIconChoice", "aiPortionMeasurementPreferenceRaw",
        "appThemeStyle", "quickAddSectionOverridesData"
    ]
    static let numberKeys = [
        "deficitCalories", "weekendDeficitCalories", GoalDays.key, "surplusCalories", "fixedGoalCalories", "manualBMRCalories",
        "manualProfileAge", "manualProfileHeightFeet", "manualProfileHeightInches", "manualProfileWeightPounds",
        "proteinGoal", ProteinByWeight.key
    ]
    static let switchKeys = [
        "hasCompletedOnboarding", "useWeekendDeficit", "calibrationWasEnabledBeforeFixed", "useAIBaseServings",
        "smartMealRemindersEnabled"
    ]

    init() {}

    init(defaults: UserDefaults) {
        for key in Self.textKeys { texts[key] = defaults.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 } }
        for key in Self.numberKeys { numbers[key] = (defaults.object(forKey: key) as? NSNumber)?.intValue }
        for key in Self.switchKeys { switches[key] = (defaults.object(forKey: key) as? NSNumber)?.boolValue }
    }

    /// Only known settings are written, whatever the file holds.
    func write(to defaults: UserDefaults) {
        for key in Self.textKeys { if let value = texts[key] { defaults.set(value, forKey: key) } }
        for key in Self.numberKeys { if let value = numbers[key] { defaults.set(value, forKey: key) } }
        for key in Self.switchKeys { if let value = switches[key] { defaults.set(value, forKey: key) } }
    }

    var foods: [String: [MealEntry]] { DayArchive.read(texts[DayArchive.foodKey] ?? "")?.days ?? [:] }
    var exercises: [String: [ExerciseEntry]] { DayArchive.read(texts[DayArchive.exerciseKey] ?? "")?.days ?? [:] }
    var hasLog: Bool { foods.values.contains { !$0.isEmpty } || exercises.values.contains { !$0.isEmpty } }

    // MARK: - Files

    enum ReadError: LocalizedError {
        case notAnExport, madeBeforeRestore

        var errorDescription: String? {
            switch self {
            case .notAnExport: "That file isn't a Calorie Tracker export."
            case .madeBeforeRestore: "That export was made before restoring was possible, so it can't be used. Nothing was changed."
            }
        }
    }

    /// Reads the backup out of an exported file.
    static func read(from data: Data) throws -> LogBackup {
        struct Export: Decodable {
            let schema: String
            let backup: LogBackup?
        }
        guard let export = try? JSONDecoder().decode(Export.self, from: data),
              export.schema.hasPrefix("calorie-tracker-export/") else { throw ReadError.notAnExport }
        guard let backup = export.backup else { throw ReadError.madeBeforeRestore }
        return backup
    }

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Backups", isDirectory: true)
    }

    /// One copy from before this version first saves anything.
    static func saveFirstCopy(defaults: UserDefaults = .standard, in folder: URL = folder) {
        let name = "Before restore update"
        guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(name).json").path) else { return }
        let backup = LogBackup(defaults: defaults)
        guard backup.texts[DayArchive.foodKey] != nil || backup.texts[DayArchive.exerciseKey] != nil else { return }
        try? backup.saveCopy(named: name, in: folder)
    }

    /// Saves a copy on this device in the same format as an export, unless one with that name exists.
    func saveCopy(named name: String, in folder: URL = folder) throws {
        struct Export: Encodable {
            let schema = "calorie-tracker-export/v6"
            let backup: LogBackup
        }
        let url = folder.appendingPathComponent("\(name).json")
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(Export(backup: self)).write(to: url, options: .atomic)
    }

    // MARK: - Restoring

    struct Restored: Equatable {
        var result: LogBackup
        var foods = 0
        var exercises = 0
        var savedFoods = 0
        var recipes = 0
        /// The calorie balance, when it's brought back too.
        var balance: Int?
    }

    /// Adds what this backup has and `current` doesn't. Nothing in `current` is removed or changed. Settings come
    /// from the backup only when nothing has been logged yet, as after reinstalling.
    func restored(onto current: LogBackup, now: Double = Date().timeIntervalSince1970) -> Restored {
        var result = current
        if !current.hasLog {
            result.texts.merge(texts) { _, backup in backup }
            result.numbers.merge(numbers) { _, backup in backup }
            result.switches.merge(switches) { _, backup in backup }
            // These describe today, not the day the backup was made.
            for key in ["lastCentralDayIdentifier", "mealEntriesData"] { result.texts[key] = current.texts[key] }
        }
        var restored = Restored(result: result)
        var added: Set<UUID> = []

        func addDays<Item: Codable & Identifiable>(_ key: String, _ type: Item.Type) -> Int where Item.ID == UUID {
            let mine = DayArchive.read(current.texts[key] ?? "", as: type)?.days ?? [:]
            let saved = DayArchive.read(texts[key] ?? "", as: type)?.days ?? [:]
            let missing = DayArchive.additions(in: saved, missingFrom: mine)
            added.formUnion(missing.values.joined().map(\.id))
            restored.result.texts[key] = StableJSON.string(saved.mapValues { _ in [] }.merging(mine) { $1 }.merging(missing, uniquingKeysWith: +))
            return missing.values.reduce(0) { $0 + $1.count }
        }
        restored.foods = addDays(DayArchive.foodKey, MealEntry.self)
        restored.exercises = addDays(DayArchive.exerciseKey, ExerciseEntry.self)

        func addList<Item: Codable & Identifiable>(_ key: String, _ type: Item.Type) -> Int where Item.ID == UUID {
            guard let saved: [Item] = Self.decode(texts[key]) else { return 0 }
            let mine: [Item]
            if let raw = current.texts[key] {
                // An unreadable list is left alone, not replaced.
                guard let decoded: [Item] = Self.decode(raw) else { return 0 }
                mine = decoded
            } else {
                mine = []
            }
            let all = DayArchive.union(mine, saved)
            added.formUnion(all.dropFirst(mine.count).map(\.id))
            restored.result.texts[key] = StableJSON.string(all)
            return all.count - mine.count
        }
        restored.savedFoods = addList("quickAddFoodsData", QuickAddFood.self)
        restored.recipes = addList("recipesData", Recipe.self)

        func fillDays<Value: Codable>(_ key: String, _ type: Value.Type) {
            guard let saved: [String: Value] = Self.decode(texts[key]) else { return }
            let mine: [String: Value]? = Self.decode(current.texts[key])
            guard mine != nil || current.texts[key] == nil else { return }
            restored.result.texts[key] = StableJSON.string(saved.merging(mine ?? [:]) { $1 })
        }
        fillDays("dailyCalorieGoalArchiveData", Int.self)
        fillDays("dailyBurnedCalorieArchiveData", Int.self)
        fillDays("dailyCalibrationOffsetArchiveData", Int.self)
        fillDays("dailyGoalTypeArchiveData", String.self)

        if let saved: [HealthWeighInDay] = Self.decode(texts["healthWeighInsData"]) {
            let mine: [HealthWeighInDay] = Self.decode(current.texts["healthWeighInsData"]) ?? []
            let days = Set(mine.map(\.dayIdentifier))
            restored.result.texts["healthWeighInsData"] = StableJSON.string(
                (mine + saved.filter { !days.contains($0.dayIdentifier) }).sorted { $0.dayIdentifier < $1.dayIdentifier }
            )
        }
        restored.result.texts["adjustmentLedgerData"] = AdjustmentLedger.combinedData(
            current.texts["adjustmentLedgerData"], texts["adjustmentLedgerData"]
        )
        restored.result.texts[NutrientGoalHistory.key] = NutrientGoalHistory.combinedData(
            current.texts[NutrientGoalHistory.key], texts[NutrientGoalHistory.key]
        )
        restored.result.texts[HealthWorkoutChanges.key] = HealthWorkoutChanges.combinedData(
            current.texts[HealthWorkoutChanges.key], texts[HealthWorkoutChanges.key]
        )

        restoreBalance(over: current, in: &restored)

        // Without this, sync would delete restored items again on account of when they were deleted before.
        var marks = SyncMerge.marks(from: restored.result.texts["syncMarksData"])
        for id in added.map(\.uuidString) where marks[id]?.deleted == true {
            marks[id] = SyncMark(at: max(now, (marks[id]?.at ?? 0) + 0.001), deleted: false)
        }
        if !marks.isEmpty { restored.result.texts["syncMarksData"] = StableJSON.string(marks) }
        return restored
    }

    /// A balance worked out while finished days were missing never counted them. This goes back to the backup's
    /// balance and counts every day finished since. Older history from iCloud once replaced newer this way.
    private func restoreBalance(over current: LogBackup, in restored: inout Restored) {
        let goalsKey = "dailyCalorieGoalArchiveData", burnedKey = "dailyBurnedCalorieArchiveData", balanceKey = "calorieBalanceStateData"
        guard let saved: CalorieBalanceState = Self.decode(texts[balanceKey]), let lastCounted = saved.lastObservedDayIdentifier,
              let today = current.texts["lastCentralDayIdentifier"], lastCounted < today,
              let mine: [String: Int] = Self.decode(current.texts[goalsKey]),
              let savedGoals: [String: Int] = Self.decode(texts[goalsKey]),
              var goals: [String: Int] = Self.decode(restored.result.texts[goalsKey]),
              var burned: [String: Int] = Self.decode(restored.result.texts[burnedKey]) else { return }
        let missing = savedGoals.keys.filter { $0 <= lastCounted && mine[$0] == nil }
        guard !missing.isEmpty else { return }

        // The older copy was made partway through its last day, so that day's totals here aren't final either.
        let savedBurned: [String: Int] = Self.decode(texts[burnedKey]) ?? [:]
        for day in missing {
            guard let before = CalorieModelEngine.dayIdentifier(before: day), mine[before] != nil,
                  let goal = savedGoals[before], let burn = savedBurned[before] else { continue }
            goals[before] = goal
            burned[before] = burn
        }
        restored.result.texts[goalsKey] = StableJSON.string(goals)
        restored.result.texts[burnedKey] = StableJSON.string(burned)

        let foods = restored.result.foods
        let types: [String: String] = Self.decode(restored.result.texts["dailyGoalTypeArchiveData"]) ?? [:]
        let goalType = restored.result.texts["goalTypeRaw"]
        let plan = BreakPlan(data: restored.result.texts[BreakPlan.key])
        func consumed(_ day: String) -> Int { foods[day]?.reduce(0) { $0 + $1.calories } ?? 0 }
        func counted(_ start: CalorieBalanceState, goal: (String) -> Int?, burned: (String) -> Int?) -> CalorieBalanceState {
            var balance = start
            while let last = balance.lastObservedDayIdentifier, let day = CalorieModelEngine.dayIdentifier(after: last), day < today {
                let isKnown = goal(day) != nil && burned(day) != nil
                balance.applyCompletedDay(
                    day, consumed: isKnown ? consumed(day) : 0, goal: goal(day) ?? 1, burned: burned(day) ?? 1,
                    isCutting: (types[day] ?? goalType) == ContentView.GoalType.deficit.rawValue, isPaused: plan?.contains(day) == true
                )
                if let plan, let next = CalorieModelEngine.dayIdentifier(after: day) {
                    balance.settleBreak(plan, over: plan.over(before: next, consumed: consumed, goal: goal), today: next)
                }
            }
            return balance
        }

        var balance = counted(saved, goal: { goals[$0] }, burned: { burned[$0] })
        if let own: CalorieBalanceState = Self.decode(current.texts[balanceKey]) {
            balance.isEnabled = own.isEnabled
            balance.countsOverGoal = own.countsOverGoal
        }
        restored.result.texts[balanceKey] = StableJSON.string(balance)
        restored.balance = balance.remainingBalanceCalories

        let ledgerKey = AdjustmentLedger.key
        if var ledger: AdjustmentLedger = Self.decode(restored.result.texts[ledgerKey]),
           let savedLedger: AdjustmentLedger = Self.decode(texts[ledgerKey]),
           savedLedger.mode == ledger.mode, let other = savedLedger.otherBalance {
            let days = ledger.days, mode = ledger.mode.other
            ledger.otherBalance = counted(other, goal: { days[$0]?[mode]?.goal ?? goals[$0] }, burned: { days[$0]?[mode]?.burned ?? burned[$0] })
            restored.result.texts[ledgerKey] = StableJSON.string(ledger)
        }
        // These went back to the older copy's along with the balance.
        if let mine: CalibrationState = Self.decode(current.texts["calibrationStateData"]),
           let saved: CalibrationState = Self.decode(texts["calibrationStateData"]), saved.appliedWeekCount > mine.appliedWeekCount {
            restored.result.texts["calibrationStateData"] = texts["calibrationStateData"]
        }
        if let mine: [String: Int] = Self.decode(current.texts["nutrientGoalsData"]),
           let saved: [String: Int] = Self.decode(texts["nutrientGoalsData"]) {
            restored.result.texts["nutrientGoalsData"] = StableJSON.string(saved.merging(mine) { $1 })
        }
    }

    private static func decode<T: Decodable>(_ raw: String?) -> T? {
        raw.flatMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
    }
}
