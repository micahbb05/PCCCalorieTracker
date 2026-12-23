import Foundation
import HealthKit
import Combine

/// Last successful step reading, saved by the app and by background refresh. Lets either one start
/// from the newest known steps when Health can't be read.
struct CachedStepMetrics: Codable {
    let dayIdentifier: String
    let steps: Int
    let distanceMeters: Double

    private static let key = "cachedTodayStepMetrics"

    static func loadToday(defaults: UserDefaults = .standard) -> CachedStepMetrics? {
        guard let raw = defaults.string(forKey: key),
              let cached = try? JSONDecoder().decode(CachedStepMetrics.self, from: Data(raw.utf8)),
              cached.dayIdentifier == CalorieModelEngine.dayIdentifier()
        else { return nil }
        return cached
    }

    func save(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: Self.key)
    }
}

enum HealthKitStepMetricsLogic {
    struct StepMetrics {
        let steps: Int
        let distanceMeters: Double
        let stepError: Error?
    }

    struct QuantityQueryResult {
        let value: Double
        let error: Error?
    }

    static func fetchTodayStepMetrics(healthStore: HKHealthStore, calendar: Calendar) async -> StepMetrics {
        let now = Date()
        return await fetchStepMetrics(
            in: DateInterval(start: calendar.startOfDay(for: now), end: now), healthStore: healthStore
        )
    }

    static func fetchStepMetrics(in interval: DateInterval, healthStore: HKHealthStore) async -> StepMetrics {
        async let stepResult = quantitySum(
            for: .stepCount,
            unit: .count(),
            healthStore: healthStore,
            interval: interval
        )
        async let distanceResult = quantitySum(
            for: .distanceWalkingRunning,
            unit: .meter(),
            healthStore: healthStore,
            interval: interval
        )

        let resolvedStepResult = await stepResult
        let resolvedDistanceResult = await distanceResult
        let stepCount = max(Int(resolvedStepResult.value.rounded()), 0)
        let distanceMeters = resolvedDistanceResult.error == nil ? max(resolvedDistanceResult.value, 0) : 0

        // Distance is optional, unless it failed because Health is locked.
        let distanceError = resolvedDistanceResult.error.flatMap {
            HealthKitReader.isTemporarilyUnavailable($0) ? $0 : nil
        }
        return StepMetrics(
            steps: stepCount,
            distanceMeters: distanceMeters,
            stepError: resolvedStepResult.error ?? distanceError
        )
    }

    static func quantitySum(
        for identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        healthStore: HKHealthStore,
        interval: DateInterval
    ) async -> QuantityQueryResult {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            return QuantityQueryResult(value: 0, error: nil)
        }

        let predicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end, options: [])

        let statsResult: QuantityQueryResult = await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, result, error in
                // "No data" is a normal answer early in the day, not a failure.
                if let error, (error as? HKError)?.code != .errorNoData {
                    continuation.resume(returning: QuantityQueryResult(value: 0, error: error))
                    return
                }
                let value = result?.sumQuantity()?.doubleValue(for: unit) ?? 0
                continuation.resume(returning: QuantityQueryResult(value: max(value, 0), error: nil))
            }
            healthStore.execute(query)
        }

        if statsResult.error != nil || statsResult.value > 0 {
            return statsResult
        }

        // Fallback path for datasets where cumulative stats can return 0 even though samples exist.
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error, (error as? HKError)?.code != .errorNoData {
                    continuation.resume(returning: QuantityQueryResult(value: 0, error: error))
                    return
                }
                let quantitySamples = (samples as? [HKQuantitySample]) ?? []
                let value = quantitySamples.reduce(0.0) { partial, sample in
                    partial + sample.quantity.doubleValue(for: unit)
                }
                continuation.resume(returning: QuantityQueryResult(value: max(value, 0), error: nil))
            }
            healthStore.execute(query)
        }
    }
}

@MainActor
final class StepActivityService: ObservableObject {
    enum AuthorizationState: Equatable {
        case unavailable
        case notDetermined
        case denied
        case authorized

        var title: String {
            switch self {
            case .unavailable:
                return "Unavailable"
            case .notDetermined:
                return "Not Connected"
            case .denied:
                return "Permission Denied"
            case .authorized:
                return "Connected"
            }
        }

        var detail: String {
            switch self {
            case .unavailable:
                return "Apple Health is not available on this device."
            case .notDetermined:
                return "Connect Apple Health to adjust your calorie goal from steps."
            case .denied:
                return "Turn on Apple Health access in Settings to use step-based calories."
            case .authorized:
                return "Today's Apple Health step count is being used to adjust your calorie goal."
            }
        }
    }

    /// Steps and distance arrive together, so they are published as one change.
    struct Reading: Equatable {
        var steps = 0
        var distanceMeters: Double = 0
        /// Day the live step count was last read for. Until it is today, the UI uses saved totals.
        var freshDayIdentifier: String?
    }

    @Published private(set) var authorizationState: AuthorizationState
    @Published private(set) var reading = Reading()
    var todayStepCount: Int { reading.steps }
    var todayDistanceMeters: Double { reading.distanceMeters }
    var freshDataDayIdentifier: String? { reading.freshDayIdentifier }
    var hasFreshDataToday: Bool { freshDataDayIdentifier == CalorieModelEngine.dayIdentifier() }
    private(set) var lastErrorMessage: String?

    private let healthStore = HKHealthStore()
    private let calendar: Calendar
    private var observerQueries: [HKObserverQuery] = []

    init() {
        var centralCalendar = Calendar(identifier: .gregorian)
        centralCalendar.timeZone = .autoupdatingCurrent
        calendar = centralCalendar
        authorizationState = HKHealthStore.isHealthDataAvailable() ? .notDetermined : .unavailable
        adoptCachedMetrics()
    }

    /// Drops steps left over from an earlier day and picks up any newer background reading.
    private func adoptCachedMetrics() {
        let cached = CachedStepMetrics.loadToday()
        if !hasFreshDataToday {
            update(steps: cached?.steps ?? 0, distanceMeters: cached?.distanceMeters ?? 0)
        } else if let cached, cached.steps > todayStepCount {
            update(steps: cached.steps, distanceMeters: cached.distanceMeters)
        }
    }

    /// Publishing an equal value would still redraw the app.
    private func update(steps: Int, distanceMeters: Double, isFresh: Bool = false) {
        let new = Reading(
            steps: steps,
            distanceMeters: distanceMeters,
            freshDayIdentifier: isFresh ? CalorieModelEngine.dayIdentifier() : reading.freshDayIdentifier
        )
        if reading != new { reading = new }
    }

    private func update(_ state: AuthorizationState) {
        if authorizationState != state { authorizationState = state }
    }

    func estimatedCaloriesToday(profile: BMRProfile?) -> Int {
        CalorieModelEngine.stepCalories(
            steps: todayStepCount, distanceMeters: todayDistanceMeters, profile: profile
        )
    }

    func refreshIfAuthorized() {
        guard HKHealthStore.isHealthDataAvailable() else {
            update(.unavailable)
            stopLiveUpdatesIfNeeded()
            update(steps: 0, distanceMeters: 0, isFresh: true)
            return
        }

        adoptCachedMetrics()
        startLiveUpdatesIfNeeded()
        queryTodaySteps()
    }

    func requestAccessAndRefresh() {
        guard HKHealthStore.isHealthDataAvailable() else {
            authorizationState = .unavailable
            lastErrorMessage = AuthorizationState.unavailable.detail
            return
        }
        guard
            let stepType = HKObjectType.quantityType(forIdentifier: .stepCount),
            let distanceType = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning)
        else {
            authorizationState = .unavailable
            return
        }

        let readTypes: Set<HKObjectType> = [stepType, distanceType]
        healthStore.requestAuthorization(toShare: [], read: readTypes) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.lastErrorMessage = error.localizedDescription
                }
                self.refreshIfAuthorized()
            }
        }
    }

    private func queryTodaySteps() {
        let dayIdentifier = CalorieModelEngine.dayIdentifier()
        Task {
            let metrics = await HealthKitStepMetricsLogic.fetchTodayStepMetrics(
                healthStore: healthStore,
                calendar: calendar
            )
            // A read that spans midnight describes the old day.
            guard dayIdentifier == CalorieModelEngine.dayIdentifier() else { return }
            handleQueryResult(
                stepCount: metrics.steps,
                distanceMeters: metrics.distanceMeters,
                error: metrics.stepError
            )
        }
    }

    private func handleQueryResult(stepCount: Int, distanceMeters: Double, error: Error?) {
        if let error, HealthKitReader.isTemporarilyUnavailable(error) {
            // Phone is locked: keep the last known steps. Observers restart on the next refresh.
            stopLiveUpdatesIfNeeded()
            return
        }
        if let error {
            lastErrorMessage = error.localizedDescription
            if let hkError = error as? HKError, hkError.code == .errorAuthorizationDenied {
                update(.denied)
            } else if HKHealthStore.isHealthDataAvailable() {
                update(.notDetermined)
            } else {
                update(.unavailable)
            }
            stopLiveUpdatesIfNeeded()
            update(steps: 0, distanceMeters: 0, isFresh: true)
            return
        }

        lastErrorMessage = nil
        update(.authorized)
        update(steps: max(stepCount, 0), distanceMeters: max(distanceMeters, 0), isFresh: true)
        CachedStepMetrics(
            dayIdentifier: CalorieModelEngine.dayIdentifier(), steps: todayStepCount, distanceMeters: todayDistanceMeters
        ).save()
    }

    private func startLiveUpdatesIfNeeded() {
        guard observerQueries.isEmpty else { return }
        guard HKHealthStore.isHealthDataAvailable() else { return }

        let identifiers: [HKQuantityTypeIdentifier] = [.stepCount, .distanceWalkingRunning]
        for identifier in identifiers {
            guard let quantityType = HKObjectType.quantityType(forIdentifier: identifier) else { continue }
            let observerQuery = HKObserverQuery(sampleType: quantityType, predicate: nil) { [weak self] _, completionHandler, error in
                Task { @MainActor in
                    defer { completionHandler() }
                    guard let self else { return }
                    if let error {
                        self.handleQueryResult(stepCount: self.todayStepCount, distanceMeters: self.todayDistanceMeters, error: error)
                    } else {
                        self.queryTodaySteps()
                    }
                }
            }
            healthStore.execute(observerQuery)
            observerQueries.append(observerQuery)
        }
    }

    private func stopLiveUpdatesIfNeeded() {
        guard !observerQueries.isEmpty else { return }
        for query in observerQueries {
            healthStore.stop(query)
        }
        observerQueries.removeAll()
    }

    deinit {
        for query in observerQueries {
            healthStore.stop(query)
        }
    }
}
