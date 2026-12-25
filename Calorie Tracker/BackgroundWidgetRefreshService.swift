import Foundation
import HealthKit
import UIKit

/// Keeps the widget, the watch, and today's saved totals current while the app isn't on screen.
///
/// All math comes from `CalorieModelEngine`. This type only gathers inputs, and it never touches
/// anything while the app is open, because the app then owns today's numbers.
@MainActor
final class BackgroundWidgetRefreshService {
    static let shared = BackgroundWidgetRefreshService()

    struct StoredState {
        var entries: [MealEntry] = []
        var dailyEntryArchive: [String: [MealEntry]] = [:]
        var exercisesByDay: [String: [ExerciseEntry]] = [:]
        var goalArchive: [String: Int] = [:]
        var burnedArchive: [String: Int] = [:]
        var goalTypeByDay: [String: String] = [:]
        var lastDayIdentifier = ""
        var trackedNutrientKeys: [String] = ["g_protein"]
        var nutrientGoals: [String: Int] = [:]
        var goalType: ContentView.GoalType = .deficit
        var deficitCalories = 500
        var surplusCalories = 300
        var weekendCalories: Int?
        var weekendDays = GoalDays.weekend
        var saveUp: SaveUpPlan?
        var breakPlan: BreakPlan?
        var fixedGoalCalories = 2000
        var bmrSource: ContentView.BMRSource = .automatic
        var manualBMRCalories = 1800
        var calibrationState: CalibrationState = .default
        var adjustmentLedger = AdjustmentLedger()
        var calorieBalanceState: CalorieBalanceState = .default
        var planningMode: CaloriePlanningMode = .weightGoal
        var weightGoalState: WeightGoalState = .default
        var selectedAppIconChoiceRaw = AppIconChoice.standard.rawValue
    }

    /// Successful Health readings for today. Nil means Health couldn't be read.
    struct Activity {
        let steps: Int
        let distanceMeters: Double
        let workouts: [ExerciseEntry]
    }

    private let healthStore = HKHealthStore()
    private let defaults = UserDefaults.standard

    func refreshSnapshot() async -> Bool {
        guard canRefresh else { return false }

        let dayIdentifier = CalorieModelEngine.dayIdentifier()
        let localProfile: HealthKitService.SyncedProfile?
        do {
            localProfile = try await HealthKitReader.profile(store: healthStore)
        } catch {
            localProfile = HealthKitReader.cachedProfile()
        }
        let workouts = try? await HealthKitReader.todayWorkouts(profile: localProfile?.bmrProfile, store: healthStore)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let steps = await HealthKitStepMetricsLogic.fetchTodayStepMetrics(healthStore: healthStore, calendar: calendar)
        let hasHealthAccess = (try? await healthStore.statusForAuthorizationRequest(
            toShare: [], read: HealthKitService.readTypes
        )) == .unnecessary

        let finishedDay = await finishedDayTotals(profile: localProfile)

        // Health reads take time. The app may have opened, or the day may have changed, meanwhile.
        guard canRefresh, dayIdentifier == CalorieModelEngine.dayIdentifier() else { return false }

        // Loaded only now, so food logged during the reads above isn't overwritten.
        var state = loadState()
        if let finishedDay {
            save(state.goalArchive, day: finishedDay.day, finishedDay.goal, key: "dailyCalorieGoalArchiveData")
            save(state.burnedArchive, day: finishedDay.day, finishedDay.burned, key: "dailyBurnedCalorieArchiveData")
            state.goalArchive[finishedDay.day] = finishedDay.goal
            state.burnedArchive[finishedDay.day] = finishedDay.burned
        }
        let profile = effectiveProfile(local: localProfile, bmrSource: state.bmrSource)
        let usesSyncedSource = usesSyncedHealthSource()

        var activity: Activity?
        if !usesSyncedSource, steps.stepError == nil, let workouts {
            let isToday = { (entry: ExerciseEntry) in
                CalorieModelEngine.dayIdentifier(for: entry.createdAt) == dayIdentifier && entry.symbolName != "figure.walk"
            }
            let synced: [ExerciseEntry] = decode("syncedTodayWorkoutsData") ?? []
            activity = Activity(
                steps: steps.steps,
                distanceMeters: steps.distanceMeters,
                workouts: HealthWorkoutChanges.load(defaults: defaults).applied(to: ContentView.effectiveWorkouts(
                    local: workouts.filter(isToday),
                    synced: synced.filter(isToday),
                    usesSyncedSource: false,
                    hasFreshLocalData: hasHealthAccess
                ))
            )
            CachedStepMetrics(
                dayIdentifier: dayIdentifier, steps: steps.steps, distanceMeters: steps.distanceMeters
            ).save(defaults: defaults)
        }

        let snapshot = Self.makeSnapshot(state: state, today: dayIdentifier, profile: profile, activity: activity)
        if activity != nil {
            persistTotals(snapshot, state: state, dayIdentifier: dayIdentifier)
        }

        let previous = WidgetSnapshotStore.load()
        WidgetSnapshotStore.save(snapshot)
        pushToWatch(snapshot, state: state, dayIdentifier: dayIdentifier, profile: profile)
        return previous.map { !WidgetSnapshotStore.isEquivalentContent($0, snapshot) } ?? true
    }

    /// Today for Siri: read again from Health when it can be, or from what was saved last.
    func currentSnapshot() async -> WidgetCalorieSnapshot {
        if await refreshSnapshot(), let saved = WidgetSnapshotStore.load(),
           CalorieModelEngine.dayIdentifier(for: saved.updatedAt) == CalorieModelEngine.dayIdentifier() { return saved }
        let state = loadState()
        return Self.makeSnapshot(
            state: state,
            today: CalorieModelEngine.dayIdentifier(),
            profile: effectiveProfile(local: HealthKitReader.cachedProfile(), bmrSource: state.bmrSource),
            activity: nil
        )
    }

    /// Final totals for a finished day the app hasn't closed out yet, including activity after the
    /// last update. With these saved, the balance is right as soon as the app opens.
    private func finishedDayTotals(
        profile localProfile: HealthKitService.SyncedProfile?
    ) async -> (day: String, goal: Int, burned: Int)? {
        let state = loadState()
        let day = state.lastDayIdentifier
        guard !day.isEmpty, day < CalorieModelEngine.dayIdentifier(),
              state.planningMode == .calorieBased, !usesSyncedHealthSource(),
              let savedGoal = state.goalArchive[day], let savedBurned = state.burnedArchive[day]
        else { return nil }
        let profile = effectiveProfile(local: localProfile, bmrSource: state.bmrSource)
        let offsets: [String: Int] = decode("dailyCalibrationOffsetArchiveData") ?? [:]
        let savedAdjustment = state.adjustmentLedger.mode == .learned
            ? state.adjustmentLedger.days[day]?.learned?.adjustment
            : offsets[day].map { BurnAdjustment(base: $0) }
        guard let fullDayBurned = try? await HealthKitReader.fullDayBurned(
            on: day,
            bmr: Self.resolvedBMR(state: state, profile: profile),
            manualExercises: state.exercisesByDay[day] ?? [],
            profile: profile,
            adjustment: savedAdjustment ?? Self.burnAdjustment(state: state),
            store: healthStore
        ) else { return nil }
        let goalType = state.goalTypeByDay[day].flatMap(ContentView.GoalType.init(rawValue:)) ?? state.goalType
        let totals = CompletedDayCorrection.totals(
            savedGoal: savedGoal, savedBurned: savedBurned, fullDayBurned: fullDayBurned, goalType: goalType
        )
        return (day, totals.goal, totals.burned)
    }

    /// Saved data is unreadable before the first unlock after a restart, and looks like a fresh install.
    private var canRefresh: Bool {
        UIApplication.shared.applicationState == .background && defaults.bool(forKey: "hasCompletedOnboarding")
    }

    // MARK: Calculation

    /// Pure, so tests can compare it with what the app shows.
    static func makeSnapshot(
        state: StoredState,
        today: String,
        profile: BMRProfile?,
        activity: Activity?,
        now: Date = Date()
    ) -> WidgetCalorieSnapshot {
        let bmr = resolvedBMR(state: state, profile: profile)
        let settings = goalSettings(state: state, bmr: bmr, profile: profile)
        let adjustment = burnAdjustment(state: state)
        let baselineBurned = adjustment.burned(formula: bmr, resting: bmr)

        let burned: Int
        if state.planningMode == .weightGoal {
            burned = settings.weightGoalTDEE
        } else if let activity {
            burned = CalorieModelEngine.burned(
                bmr: bmr,
                stepCalories: CalorieModelEngine.stepCalories(
                    steps: activity.steps, distanceMeters: activity.distanceMeters, profile: profile
                ),
                exercises: (state.exercisesByDay[today] ?? []) + activity.workouts,
                profile: profile,
                adjustment: adjustment
            )
        } else {
            burned = state.burnedArchive[today] ?? baselineBurned
        }

        let balance = balance(for: today, state: state, settings: settings)
        let goal = settings.goal(burned: burned, on: today, balance: balance)
        let entries = entries(for: today, state: state)
        let consumed = max(entries.reduce(0) { $0 + $1.calories }, 0)
        let nextDay = CalorieModelEngine.nextDayBaseline(
            after: today,
            consumed: consumed,
            goal: goal,
            burned: burned,
            baselineBurned: baselineBurned,
            settings: settings,
            balance: balance,
            earlierBreakOver: breakOver(before: today, state: state, settings: settings)
        )

        return WidgetCalorieSnapshot(
            updatedAt: now,
            consumedCalories: consumed,
            goalCalories: goal,
            burnedCalories: burned,
            caloriesLeft: max(goal - consumed, 0),
            progress: Double(consumed) / Double(goal),
            goalTypeRaw: settings.goalType(on: today).rawValue,
            selectedAppIconChoiceRaw: state.selectedAppIconChoiceRaw,
            trackedNutrients: trackedNutrients(entries: entries, state: state),
            nextDayGoalCalories: nextDay?.goal,
            nextDayBurnedCalories: nextDay?.burned
        )
    }

    /// The saved balance only rolls forward when the app opens, so account for a finished day here.
    private static func balance(
        for today: String,
        state: StoredState,
        settings: CalorieModelEngine.GoalSettings
    ) -> CalorieBalanceState {
        var balance = state.calorieBalanceState
        let lastDay = state.lastDayIdentifier
        guard !lastDay.isEmpty, lastDay < today,
              let goal = state.goalArchive[lastDay],
              let burned = state.burnedArchive[lastDay] else { return balance }
        let lastDayGoalType = state.planningMode == .weightGoal
            ? settings.goalType
            : state.goalTypeByDay[lastDay].flatMap(ContentView.GoalType.init(rawValue:)) ?? settings.goalType
        balance.applyCompletedDay(
            lastDay,
            consumed: entries(for: lastDay, state: state).reduce(0) { $0 + $1.calories },
            goal: goal,
            burned: burned,
            isCutting: lastDayGoalType == .deficit,
            isPaused: settings.isOnBreak(on: lastDay)
        )
        if let plan = settings.usableBreak {
            balance.settleBreak(plan, over: breakOver(before: today, state: state, settings: settings), today: today)
        }
        return balance
    }

    private static func breakOver(
        before day: String, state: StoredState, settings: CalorieModelEngine.GoalSettings
    ) -> Int {
        settings.usableBreak?.over(
            before: day,
            consumed: { entries(for: $0, state: state).reduce(0) { $0 + $1.calories } },
            goal: { state.goalArchive[$0] }
        ) ?? 0
    }

    /// Mirrors `ContentView.burnAdjustment`.
    private static func burnAdjustment(state: StoredState) -> BurnAdjustment {
        guard state.planningMode == .calorieBased, state.calibrationState.isEnabled, state.goalType != .fixed else {
            return .none
        }
        if state.adjustmentLedger.mode == .learned, let learned = state.adjustmentLedger.learnedAdjustment {
            return learned
        }
        return BurnAdjustment(base: state.calibrationState.calibrationOffsetCalories)
    }

    private static func resolvedBMR(state: StoredState, profile: BMRProfile?) -> Int {
        state.bmrSource == .manual
            ? state.manualBMRCalories
            : CalorieModelEngine.bmr(for: profile) ?? state.manualBMRCalories
    }

    private static func goalSettings(
        state: StoredState,
        bmr: Int,
        profile: BMRProfile?
    ) -> CalorieModelEngine.GoalSettings {
        let plan = CalorieModelEngine.weightGoalPlan(
            state: state.weightGoalState, bmr: bmr, profileWeightPounds: profile?.weightPounds
        )
        return CalorieModelEngine.GoalSettings(
            planningMode: state.planningMode,
            goalType: state.planningMode == .weightGoal ? plan.goalType : state.goalType,
            deficitCalories: state.deficitCalories,
            surplusCalories: state.surplusCalories,
            weekendCalories: state.weekendCalories,
            weekendDays: state.weekendDays,
            fixedGoalCalories: state.fixedGoalCalories,
            weightGoalTDEE: plan.tdee,
            weightGoalCalories: plan.calories,
            saveUp: state.saveUp,
            breakPlan: state.breakPlan
        )
    }

    private static func entries(for dayIdentifier: String, state: StoredState) -> [MealEntry] {
        state.dailyEntryArchive[dayIdentifier] ?? state.entries.filter {
            CalorieModelEngine.dayIdentifier(for: $0.createdAt) == dayIdentifier
        }
    }

    private static func trackedNutrients(
        entries: [MealEntry],
        state: StoredState
    ) -> [WidgetCalorieSnapshot.TrackedNutrient] {
        state.trackedNutrientKeys
            .filter { !NutrientCatalog.nonTrackableKeys.contains($0.lowercased()) }
            .prefix(3)
            .map { key in
                let definition = NutrientCatalog.definition(for: key)
                let total = max(entries.reduce(0) { $0 + ($1.nutrientValues.nutrient(key) ?? 0) }, 0)
                let goal = max(state.nutrientGoals[key] ?? definition.defaultGoal, 1)
                return .init(
                    key: key,
                    name: definition.name,
                    unit: definition.unit,
                    total: total,
                    goal: goal,
                    progress: min(Double(total) / Double(goal), 9.99)
                )
            }
    }

    // MARK: Inputs

    /// Mirrors `ContentView.effectiveHealthProfile`.
    private func effectiveProfile(
        local: HealthKitService.SyncedProfile?,
        bmrSource: ContentView.BMRSource
    ) -> BMRProfile? {
        if bmrSource == .bodyDetails {
            let manual = BMRProfile(
                age: defaults.integer(forKey: "manualProfileAge"),
                sex: BMRSex(rawValue: defaults.string(forKey: "manualProfileSexRaw") ?? "") ?? .male,
                heightFeet: defaults.integer(forKey: "manualProfileHeightFeet"),
                heightInches: defaults.integer(forKey: "manualProfileHeightInches"),
                weightPounds: defaults.integer(forKey: "manualProfileWeightPounds")
            )
            if manual.problem == nil { return manual }
        }
        let synced: HealthKitService.SyncedProfile? = decode("syncedHealthProfileData")
        if isCurrentDevicePrimaryHealthSource() {
            return (local ?? synced)?.bmrProfile
        }
        return (synced ?? (primaryHealthSourceDeviceID().isEmpty ? local : nil))?.bmrProfile
    }

    /// Mirrors `ContentView.shouldUseSyncedPrimaryHealthSource`.
    private func usesSyncedHealthSource() -> Bool {
        if primaryHealthSourceDeviceID().isEmpty {
            return currentCloudOriginDeviceType() != .iphone && syncedHealthSourceDeviceType() == .iphone
        }
        return !isCurrentDevicePrimaryHealthSource()
    }

    private func currentCloudOriginDeviceType() -> CloudSyncOriginDeviceType {
        switch UIDevice.current.userInterfaceIdiom {
        case .phone:
            return .iphone
        case .pad:
            return .ipad
        case .mac:
            return .mac
        default:
            return .unknown
        }
    }

    private func syncedHealthSourceDeviceType() -> CloudSyncOriginDeviceType {
        let raw = defaults.string(forKey: "syncedHealthSourceDeviceTypeRaw") ?? ""
        return CloudSyncOriginDeviceType(rawValue: raw) ?? .unknown
    }

    private func syncedHealthSourceDeviceID() -> String {
        defaults.string(forKey: "syncedHealthSourceDeviceID") ?? ""
    }

    private func currentHealthSourceDeviceID() -> String {
        AppDeviceIdentity.currentDeviceID(defaults: defaults)
    }

    private func primaryHealthSourceDeviceID() -> String {
        defaults.string(forKey: "primaryHealthSourceDeviceID") ?? ""
    }

    private func isCurrentDevicePrimaryHealthSource() -> Bool {
        let primaryID = primaryHealthSourceDeviceID()
        if primaryID.isEmpty {
            let syncedID = syncedHealthSourceDeviceID()
            if !syncedID.isEmpty {
                return syncedID == currentHealthSourceDeviceID()
            }
            return currentCloudOriginDeviceType() == .iphone
        }
        return primaryID == currentHealthSourceDeviceID()
    }

    private func loadState() -> StoredState {
        // Fallbacks match the `@AppStorage` defaults in ContentView, which aren't stored until changed.
        func int(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            min(max((defaults.object(forKey: key) as? NSNumber)?.intValue ?? fallback, range.lowerBound), range.upperBound)
        }
        func raw<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }

        var state = StoredState()
        state.entries = decode("mealEntriesData") ?? []
        state.dailyEntryArchive = decode("dailyEntryArchiveData") ?? [:]
        state.exercisesByDay = decode("dailyExerciseArchiveData") ?? [:]
        state.goalArchive = decode("dailyCalorieGoalArchiveData") ?? [:]
        state.burnedArchive = decode("dailyBurnedCalorieArchiveData") ?? [:]
        state.goalTypeByDay = decode("dailyGoalTypeArchiveData") ?? [:]
        state.lastDayIdentifier = defaults.string(forKey: "lastCentralDayIdentifier") ?? ""
        state.trackedNutrientKeys = decode("trackedNutrientsData") ?? state.trackedNutrientKeys
        state.nutrientGoals = decode("nutrientGoalsData") ?? [:]
        state.goalType = raw("goalTypeRaw", state.goalType)
        state.deficitCalories = int("deficitCalories", state.deficitCalories, 0...2500)
        state.surplusCalories = int("surplusCalories", state.surplusCalories, 0...2500)
        state.weekendCalories = defaults.bool(forKey: "useWeekendDeficit")
            ? int("weekendDeficitCalories", 0, 0...2500)
            : nil
        state.weekendDays = int(GoalDays.key, GoalDays.weekend, 0...GoalDays.everyDay)
        state.saveUp = decode(SaveUpPlan.key)
        state.breakPlan = decode(BreakPlan.key)
        state.fixedGoalCalories = int("fixedGoalCalories", state.fixedGoalCalories, 1...6000)
        state.bmrSource = raw("bmrSourceRaw", state.bmrSource)
        state.manualBMRCalories = int("manualBMRCalories", state.manualBMRCalories, 800...4000)
        state.calibrationState = decode("calibrationStateData") ?? .default
        state.adjustmentLedger = .load(defaults: defaults)
        state.calorieBalanceState = decode("calorieBalanceStateData") ?? .default
        state.planningMode = raw("caloriePlanningModeRaw", state.planningMode)
        state.weightGoalState = decode("weightGoalStateData") ?? .default
        state.selectedAppIconChoiceRaw = defaults.string(forKey: "selectedAppIconChoice") ?? state.selectedAppIconChoiceRaw
        // Food logged on the Watch isn't in the log until the app opens.
        let today = CalorieModelEngine.dayIdentifier()
        state.dailyEntryArchive[today] = WatchFoodStore(defaults: defaults).withWaiting(Self.entries(for: today, state: state), on: today)
        return state
    }

    private func decode<T: Decodable>(_ key: String) -> T? {
        guard let stored = defaults.string(forKey: key), !stored.isEmpty else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(stored.utf8))
    }

    // MARK: Outputs

    private func persistTotals(_ snapshot: WidgetCalorieSnapshot, state: StoredState, dayIdentifier: String) {
        save(state.goalArchive, day: dayIdentifier, snapshot.goalCalories, key: "dailyCalorieGoalArchiveData")
        save(state.burnedArchive, day: dayIdentifier, snapshot.burnedCalories, key: "dailyBurnedCalorieArchiveData")
    }

    private func save(_ archive: [String: Int], day: String, _ value: Int, key: String) {
        // An archive that exists but didn't decode must not be replaced with a single day.
        if archive.isEmpty, !(defaults.string(forKey: key) ?? "").isEmpty,
           (decode(key) as [String: Int]?) == nil { return }
        guard archive[day] != value else { return }
        var updated = archive
        updated[day] = value
        guard let json = StableJSON.string(updated) else { return }
        defaults.set(json, forKey: key)
    }

    private func pushToWatch(
        _ snapshot: WidgetCalorieSnapshot,
        state: StoredState,
        dayIdentifier: String,
        profile: BMRProfile?
    ) {
        // The menu is left out: the watch keeps the one it already has.
        let context: [String: Any] = [
            "goalCalories": snapshot.goalCalories,
            "burnedCalories": snapshot.burnedCalories,
            "activityCalories": max(snapshot.burnedCalories - Self.resolvedBMR(state: state, profile: profile), 0),
            "currentMealTitle": NutrisliceMenuService().currentMenuType().title,
            "goalTypeRaw": snapshot.goalTypeRaw,
            "selectedAppIconChoiceRaw": snapshot.selectedAppIconChoiceRaw,
            "entries": WatchAppSyncService.entriesPayload(for: Self.entries(for: dayIdentifier, state: state))
        ]
        let foods = WatchFoodStore(defaults: defaults).payload(includingWaiting: true)
        WatchAppSyncService.shared.push(context: context.merging(foods) { context, _ in context })
    }
}

@MainActor
final class HealthKitBackgroundObserver {
    static let shared = HealthKitBackgroundObserver()

    private let healthStore = HKHealthStore()
    private var observerQueries: [HKObserverQuery] = []
    private var isStarted = false

    func start() {
        guard HKHealthStore.isHealthDataAvailable(), !isStarted else { return }
        isStarted = true

        let sampleTypes = observedSampleTypes()
        for type in sampleTypes {
            registerObserver(for: type)
        }
    }

    private func observedSampleTypes() -> [HKSampleType] {
        var types: [HKSampleType] = [HKObjectType.workoutType()]
        if let stepCount = HKObjectType.quantityType(forIdentifier: .stepCount) {
            types.append(stepCount)
        }
        if let walkingDistance = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning) {
            types.append(walkingDistance)
        }
        return types
    }

    private func registerObserver(for sampleType: HKSampleType) {
        let query = HKObserverQuery(sampleType: sampleType, predicate: nil) { _, completionHandler, _ in
            Task { @MainActor in
                _ = await BackgroundWidgetRefreshService.shared.refreshSnapshot()
                completionHandler()
            }
        }
        healthStore.execute(query)
        observerQueries.append(query)
        // Wakes the app when new activity is recorded, so the widget stays current without opening it.
        healthStore.enableBackgroundDelivery(for: sampleType, frequency: .hourly) { _, _ in }
    }
}
