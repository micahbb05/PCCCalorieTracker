import Foundation
import HealthKit

/// Health reads shared by the app and background refresh, so both see the same data.
///
/// Health is encrypted while the phone is locked. Reads then throw, which must never be mistaken
/// for "no steps" or "no workouts": callers keep the last known values instead.
enum HealthKitReader {
    static let cachedProfileKey = "cachedHealthProfileData"

    static func isTemporarilyUnavailable(_ error: Error) -> Bool {
        (error as? HKError)?.code == .errorDatabaseInaccessible
    }

    static func samples(
        of type: HKSampleType,
        predicate: NSPredicate?,
        limit: Int = HKObjectQueryNoLimit,
        sort: NSSortDescriptor,
        store: HKHealthStore
    ) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            store.execute(HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: [sort]) { _, samples, error in
                if let error, (error as? HKError)?.code != .errorNoData {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: samples ?? [])
                }
            })
        }
    }

    static func todayWorkouts(profile: BMRProfile?, store: HKHealthStore) async throws -> [ExerciseEntry] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let now = Date()
        return try await workouts(
            in: DateInterval(start: calendar.startOfDay(for: now), end: now), profile: profile, store: store
        )
    }

    static func workouts(
        in interval: DateInterval,
        profile: BMRProfile?,
        store: HKHealthStore
    ) async throws -> [ExerciseEntry] {
        try await exercises(from: try await rawWorkouts(in: interval, store: store), profile: profile, store: store)
    }

    /// The workouts as exercise, each with the walking calories its steps would count for a second time.
    static func exercises(
        from workouts: [HKWorkout], profile: BMRProfile?, store: HKHealthStore
    ) async throws -> [ExerciseEntry] {
        let spans = Dictionary(
            workouts.map { ($0.uuid, DateInterval(start: $0.startDate, end: max($0.endDate, $0.startDate))) },
            uniquingKeysWith: { first, _ in first }
        )
        var exercises: [ExerciseEntry] = []
        for entry in HealthKitWorkoutMapper.makeExerciseEntries(from: workouts, profile: profile) {
            // A run's steps are worked out from its distance.
            guard entry.exerciseType != .running, let span = spans[entry.id], span.duration > 0 else {
                exercises.append(entry)
                continue
            }
            let metrics = await HealthKitStepMetricsLogic.fetchStepMetrics(in: span, healthStore: store)
            if let error = metrics.stepError, isTemporarilyUnavailable(error) { throw error }
            exercises.append(entry.replacingWalking(CalorieModelEngine.stepCalories(
                steps: metrics.steps, distanceMeters: metrics.distanceMeters, profile: profile
            )))
        }
        return exercises
    }

    /// Every workout Health has, walks and duplicates included.
    static func rawWorkouts(in interval: DateInterval, store: HKHealthStore) async throws -> [HKWorkout] {
        let samples = try await samples(
            of: HKObjectType.workoutType(),
            predicate: HKQuery.predicateForSamples(
                withStart: interval.start, end: interval.end, options: .strictStartDate
            ),
            sort: NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true),
            store: store
        )
        return samples.compactMap { $0 as? HKWorkout }
    }

    /// Totals for each day in one read. Days without data are left out.
    static func dailyTotals(
        for identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        in interval: DateInterval,
        store: HKHealthStore
    ) async throws -> [String: Double] {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return [:] }
        let calendar = CalorieModelEngine.calendar
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end),
                options: .cumulativeSum,
                anchorDate: calendar.startOfDay(for: interval.start),
                intervalComponents: DateComponents(day: 1)
            )
            query.initialResultsHandler = { _, collection, error in
                if let error, (error as? HKError)?.code != .errorNoData {
                    continuation.resume(throwing: error)
                    return
                }
                var totals: [String: Double] = [:]
                for statistics in collection?.statistics() ?? [] {
                    guard let sum = statistics.sumQuantity() else { continue }
                    totals[CalorieModelEngine.dayIdentifier(for: statistics.startDate)] = sum.doubleValue(for: unit)
                }
                continuation.resume(returning: totals)
            }
            store.execute(query)
        }
    }

    /// Calories burned over a whole finished day. Throws when Health can't be read right now.
    static func fullDayBurned(
        on dayIdentifier: String,
        bmr: Int,
        manualExercises: [ExerciseEntry],
        profile: BMRProfile?,
        adjustment: BurnAdjustment,
        store: HKHealthStore
    ) async throws -> Int? {
        guard let interval = CalorieModelEngine.interval(ofDay: dayIdentifier) else { return nil }
        let steps = await HealthKitStepMetricsLogic.fetchStepMetrics(in: interval, healthStore: store)
        if let error = steps.stepError { throw error }
        // The saved burn already has the user's corrections, so this must too or they'd be undone.
        let workouts = HealthWorkoutChanges.load().applied(to: try await workouts(in: interval, profile: profile, store: store))
        return CalorieModelEngine.burned(
            bmr: bmr,
            stepCalories: CalorieModelEngine.stepCalories(
                steps: steps.steps, distanceMeters: steps.distanceMeters, profile: profile
            ),
            exercises: manualExercises + workouts,
            profile: profile,
            adjustment: adjustment
        )
    }

    // Health answers these two by making the caller wait, so they stay off the main thread. A slow answer would freeze the app.
    @concurrent private nonisolated static func biologicalSex(store: HKHealthStore) async throws -> HKBiologicalSex {
        try store.biologicalSex().biologicalSex
    }

    @concurrent private nonisolated static func birthDate(store: HKHealthStore) async throws -> DateComponents {
        try store.dateOfBirthComponents()
    }

    /// Nil when Health has no usable profile; throws when it can't be read right now.
    static func profile(store: HKHealthStore) async throws -> HealthKitService.SyncedProfile? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let sex: BMRSex
        switch try await biologicalSex(store: store) {
        case .male: sex = .male
        case .female: sex = .female
        default: return nil
        }
        guard let birthDate = calendar.date(from: try await birthDate(store: store)) else { return nil }
        let age = calendar.dateComponents([.year], from: birthDate, to: Date()).year ?? 0
        guard age > 0 else { return nil }

        let height = try await latestValue(for: .height, unit: .inch(), store: store)
        let weight = try await latestValue(for: .bodyMass, unit: .pound(), store: store)
        guard let height, let weight else { return nil }
        let inches = Int(height.rounded())
        let pounds = Int(weight.rounded())
        guard inches > 0, pounds > 0 else { return nil }
        return HealthKitService.SyncedProfile(
            age: age, sex: sex, heightFeet: inches / 12, heightInches: inches % 12, weightPounds: pounds
        )
    }

    /// Whether Health was read and has no complete profile. Nil when it couldn't be read, which says nothing.
    static func hasNoProfile(store: HKHealthStore) async -> Bool? {
        guard HKHealthStore.isHealthDataAvailable() else { return true }
        do {
            return try await profile(store: store) == nil
        } catch let error as HKError {
            return [.errorNoData, .errorAuthorizationNotDetermined, .errorAuthorizationDenied].contains(error.code) ? true : nil
        } catch {
            return nil
        }
    }

    /// Whatever body details Health has, even when some are missing. Weight and height are rounded.
    static func bodyDetails(store: HKHealthStore) async -> (age: Int?, sex: BMRSex?, heightInches: Int?, weightPounds: Int?) {
        let sex: BMRSex? = switch try? await biologicalSex(store: store) {
        case .male: .male
        case .female: .female
        default: nil
        }
        let birthDate = (try? await birthDate(store: store)).flatMap { Calendar(identifier: .gregorian).date(from: $0) }
        let age = birthDate.flatMap { Calendar(identifier: .gregorian).dateComponents([.year], from: $0, to: Date()).year }
        let height = try? await latestValue(for: .height, unit: .inch(), store: store)
        let weight = try? await latestValue(for: .bodyMass, unit: .pound(), store: store)
        return (age, sex, height.map { Int($0.rounded()) }, weight.map { Int($0.rounded()) })
    }

    private static func latestValue(
        for identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        store: HKHealthStore
    ) async throws -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }
        let samples = try await samples(
            of: type,
            predicate: HKQuery.predicateForSamples(withStart: nil, end: Date()),
            limit: 200,
            sort: NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false),
            store: store
        ).compactMap { $0 as? HKQuantitySample }
        return HealthKitService.preferredIPhoneSamples(from: samples).first?.quantity.doubleValue(for: unit)
    }

    static func cachedProfile(defaults: UserDefaults = .standard) -> HealthKitService.SyncedProfile? {
        defaults.string(forKey: cachedProfileKey).flatMap {
            try? JSONDecoder().decode(HealthKitService.SyncedProfile.self, from: Data($0.utf8))
        }
    }

    static func cacheProfile(_ profile: HealthKitService.SyncedProfile?, defaults: UserDefaults = .standard) {
        guard let profile, let data = try? JSONEncoder().encode(profile) else {
            defaults.removeObject(forKey: cachedProfileKey)
            return
        }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: cachedProfileKey)
    }
}
