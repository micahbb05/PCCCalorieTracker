import Foundation
import HealthKit
import Combine

@MainActor
final class HealthKitService: ObservableObject {
    enum AuthorizationState: Equatable {
        case unavailable
        case notConnected
        case connected

        var title: String {
            switch self {
            case .unavailable:
                return "Unavailable"
            case .notConnected:
                return "Connect Health"
            case .connected:
                return "Connected"
            }
        }

        var detail: String {
            switch self {
            case .unavailable:
                return "Health data is not available on this device."
            case .notConnected:
                return "Connect Apple Health to read height, weight, sex, and age for more accurate calorie estimates."
            case .connected:
                return "BMR is calculated from Health data."
            }
        }
    }

    struct SyncedProfile: Codable, Equatable {
        let age: Int
        let sex: BMRSex
        let heightFeet: Int
        let heightInches: Int
        let weightPounds: Int

        var bmrProfile: BMRProfile {
            BMRProfile(
                age: age,
                sex: sex,
                heightFeet: heightFeet,
                heightInches: heightInches,
                weightPounds: weightPounds
            )
        }

        var heightDisplay: String {
            "\(heightFeet) ft \(heightInches) in"
        }

        var weightDisplay: String {
            "\(weightPounds) lb"
        }
    }

    @Published private(set) var authorizationState: AuthorizationState = .notConnected
    @Published private(set) var profile: SyncedProfile?
    private(set) var lastErrorMessage: String?
    /// Day that `todayWorkouts` was last read for. Older readings must not be used as today's.
    @Published private(set) var freshDataDayIdentifier: String?
    var hasFreshDataToday: Bool { freshDataDayIdentifier == CalorieModelEngine.dayIdentifier() }

    /// Today's workouts from Health, mapped to ExerciseEntry for calorie integration.
    @Published private(set) var todayWorkouts: [ExerciseEntry] = []
    @Published private(set) var reducedBodyMassHistory: [HealthWeighInDay] = []

    private let healthStore = HKHealthStore()
    private let calendar: Calendar

    init() {
        var centralCalendar = Calendar(identifier: .gregorian)
        centralCalendar.timeZone = .autoupdatingCurrent
        calendar = centralCalendar

        if !HKHealthStore.isHealthDataAvailable() {
            authorizationState = .unavailable
        } else {
            // Start from the last known profile so BMR doesn't jump once Health responds.
            profile = HealthKitReader.cachedProfile()
            Task {
                await refreshIfPossible()
            }
        }
    }

    /// Publishing an equal value would still redraw the app, and this refreshes every two minutes.
    private func update<Value: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<HealthKitService, Value>, _ value: Value
    ) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    func refreshIfPossible() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            update(\.authorizationState, .unavailable)
            update(\.profile, nil)
            update(\.todayWorkouts, [])
            update(\.reducedBodyMassHistory, [])
            update(\.freshDataDayIdentifier, CalorieModelEngine.dayIdentifier())
            return
        }

        do {
            let status = try await authorizationRequestStatus()
            update(\.authorizationState, (status == .unnecessary || hasAnyReadAuthorization) ? .connected : .notConnected)
            guard authorizationState == .connected else {
                update(\.profile, nil)
                HealthKitReader.cacheProfile(nil)
                update(\.todayWorkouts, [])
                update(\.freshDataDayIdentifier, CalorieModelEngine.dayIdentifier())
                return
            }
            let dayIdentifier = CalorieModelEngine.dayIdentifier()
            try await loadHealthData()
            // A read that spans midnight describes the old day; the next refresh covers the new one.
            guard dayIdentifier == CalorieModelEngine.dayIdentifier() else { return }
            update(\.freshDataDayIdentifier, dayIdentifier)
        } catch where HealthKitReader.isTemporarilyUnavailable(error) {
            // Phone is locked: keep the last known values.
        } catch {
            lastErrorMessage = error.localizedDescription
            update(\.authorizationState, .notConnected)
            update(\.freshDataDayIdentifier, CalorieModelEngine.dayIdentifier())
        }
    }

    func requestAccessAndRefresh() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            update(\.authorizationState, .unavailable)
            return
        }

        do {
            try await requestAuthorization()
            await refreshIfPossible()
        } catch {
            lastErrorMessage = error.localizedDescription
            update(\.authorizationState, .notConnected)
        }
    }

    private func requestAuthorization() async throws {
        let readTypes = Self.readTypes
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            healthStore.requestAuthorization(toShare: [], read: readTypes) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: NSError(domain: "HealthKitService", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "Health access was not granted."
                    ]))
                }
            }
        }
    }

    enum WeightError: LocalizedError {
        case unavailable, denied, unanswered

        var errorDescription: String? {
            switch self {
            case .unavailable: "Apple Health isn't available on this device."
            case .denied: "To save your weight, open the Health app, tap your picture, Apps, then Calorie Tracker, and turn on Weight under what it can write."
            case .unanswered: "Health hasn't been allowed to save your weight yet. Tap Save again and turn on Weight."
            }
        }
    }

    static let weightRange = 50.0...1000.0

    /// Adds a weigh-in to Health. Writing is only asked for here, so it never affects the connection to read.
    func saveWeight(pounds: Double, at date: Date = Date()) async throws {
        let store = healthStore, readTypes = Self.readTypes
        // Checking permission waits for Health to answer, which would freeze the screen from here.
        try await Task.detached { try await Self.save(pounds: pounds, at: date, in: store, readTypes: readTypes) }.value
        await refreshIfPossible()
    }

    nonisolated static func save(pounds: Double, at date: Date, in healthStore: HKHealthStore, readTypes: Set<HKObjectType>) async throws {
        guard HKHealthStore.isHealthDataAvailable(),
              let type = HKObjectType.quantityType(forIdentifier: .bodyMass) else { throw WeightError.unavailable }
        // Weight was first asked for only to read, and Health can report that as denied for writing.
        // Asking again shows nothing once the person has answered, so ask unless writing is known to be allowed.
        if healthStore.authorizationStatus(for: type) != .sharingAuthorized {
            try await healthStore.requestAuthorization(toShare: [type], read: readTypes)
        }
        let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: .pound(), doubleValue: pounds), start: date, end: date)
        do {
            try await healthStore.save(sample)
        } catch let error as HKError where error.code == .errorAuthorizationDenied {
            throw WeightError.denied
        } catch let error as HKError where error.code == .errorAuthorizationNotDetermined {
            throw WeightError.unanswered
        }
        // Logging again right away corrects a typo, so the first one this app saved goes away.
        let mistaken = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForSamples(withStart: date.addingTimeInterval(-600), end: date, options: .strictStartDate),
            NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObject(with: sample.uuid)),
        ])
        _ = try? await healthStore.deleteObjects(of: type, predicate: mistaken)
    }

    private func authorizationRequestStatus() async throws -> HKAuthorizationRequestStatus {
        let readTypes = Self.readTypes
        return try await withCheckedThrowingContinuation { continuation in
            healthStore.getRequestStatusForAuthorization(toShare: [], read: readTypes) { status, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: status)
                }
            }
        }
    }

    private func loadHealthData() async throws {
        let fetchedProfile = try await fetchProfile()
        async let fetchedWorkouts = HealthKitReader.todayWorkouts(profile: fetchedProfile?.bmrProfile, store: healthStore)
        async let fetchedReducedBodyMassHistory = fetchReducedBodyMassHistory(days: 21)

        let workouts = try await fetchedWorkouts
        let history = await fetchedReducedBodyMassHistory

        update(\.profile, fetchedProfile)
        HealthKitReader.cacheProfile(fetchedProfile)
        update(\.todayWorkouts, workouts)
        update(\.reducedBodyMassHistory, history)
        lastErrorMessage = nil
    }

    func refreshWorkouts() async {
        guard authorizationState == .connected else { return }
        if let workouts = try? await HealthKitReader.todayWorkouts(profile: profile?.bmrProfile, store: healthStore) {
            update(\.todayWorkouts, workouts)
        }
    }

    func fetchReducedBodyMassHistory(days: Int? = 21) async -> [HealthWeighInDay] {
        guard authorizationState == .connected || profile != nil else {
            return []
        }
        guard
            let bodyMassType = HKObjectType.quantityType(forIdentifier: .bodyMass)
        else {
            return []
        }
        if let days, days <= 0 {
            return []
        }

        let startOfToday = calendar.startOfDay(for: Date())
        let startDate = days.flatMap { calendar.date(byAdding: .day, value: -($0 - 1), to: startOfToday) }
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: Date(), options: .strictStartDate)
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)

        let samples: [HKQuantitySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: bodyMassType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [sortDescriptor]) { _, querySamples, _ in
                continuation.resume(returning: (querySamples as? [HKQuantitySample]) ?? [])
            }
            healthStore.execute(query)
        }

        let grouped = Dictionary(grouping: samples) { sample in
            centralDayIdentifier(for: sample.startDate)
        }

        let orderedDayIDs = grouped.keys.sorted()
        return orderedDayIDs.compactMap { dayID in
            guard let daySamples = grouped[dayID], !daySamples.isEmpty else { return nil }
            let preferredDaySamples = Self.preferredIPhoneSamples(from: daySamples)

            let sortedByTime = preferredDaySamples.sorted { $0.startDate < $1.startDate }
            let metadata = sortedByTime.map {
                HealthWeighInSampleMetadata(
                    timestamp: $0.startDate,
                    pounds: $0.quantity.doubleValue(for: .pound())
                )
            }

            let morningSamples = sortedByTime.filter { isMorningWindow(date: $0.startDate) }
            if let selected = morningSamples.first {
                return HealthWeighInDay(
                    dayIdentifier: dayID,
                    representativePounds: selected.quantity.doubleValue(for: .pound()),
                    selectedSampleDate: selected.startDate,
                    selectionMethod: .morningEarliest,
                    sampleCount: sortedByTime.count,
                    samples: metadata
                )
            }

            guard let selected = sortedByTime.min(by: { lhs, rhs in
                let left = lhs.quantity.doubleValue(for: .pound())
                let right = rhs.quantity.doubleValue(for: .pound())
                if left == right {
                    return lhs.startDate < rhs.startDate
                }
                return left < right
            }) else {
                return nil
            }

            return HealthWeighInDay(
                dayIdentifier: dayID,
                representativePounds: selected.quantity.doubleValue(for: .pound()),
                selectedSampleDate: selected.startDate,
                selectionMethod: .dayMinimum,
                sampleCount: sortedByTime.count,
                samples: metadata
            )
        }
    }

    private func fetchProfile() async throws -> SyncedProfile? {
        do {
            return try await HealthKitReader.profile(store: healthStore)
        } catch where !HealthKitReader.isTemporarilyUnavailable(error) {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    nonisolated static func preferredIPhoneSamples<T: HKSample>(from samples: [T]) -> [T] {
        let iPhoneSamples = samples.filter { isIPhoneSourceRevision($0.sourceRevision) }
        return iPhoneSamples.isEmpty ? samples : iPhoneSamples
    }

    nonisolated private static func isIPhoneSourceRevision(_ sourceRevision: HKSourceRevision) -> Bool {
        if let productType = sourceRevision.productType?.lowercased(), productType.contains("iphone") {
            return true
        }
        if sourceRevision.source.name.lowercased().contains("iphone") {
            return true
        }
        if sourceRevision.source.bundleIdentifier.lowercased().contains("iphone") {
            return true
        }
        return false
    }

    private func centralDayIdentifier(for date: Date) -> String {
        let startOfDay = calendar.startOfDay(for: date)
        let components = calendar.dateComponents([.year, .month, .day], from: startOfDay)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 1, components.day ?? 1)
    }

    private func isMorningWindow(date: Date) -> Bool {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        let minutes = hour * 60 + minute
        return minutes >= 180 && minutes <= 720
    }

    static var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = []

        if let biologicalSex = HKObjectType.characteristicType(forIdentifier: .biologicalSex) {
            types.insert(biologicalSex)
        }
        if let dateOfBirth = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) {
            types.insert(dateOfBirth)
        }

        if let height = HKObjectType.quantityType(forIdentifier: .height) {
            types.insert(height)
        }
        if let weight = HKObjectType.quantityType(forIdentifier: .bodyMass) {
            types.insert(weight)
        }
        if let stepCount = HKObjectType.quantityType(forIdentifier: .stepCount) {
            types.insert(stepCount)
        }
        if let walkingDistance = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning) {
            types.insert(walkingDistance)
        }
        types.insert(HKObjectType.workoutType())
        return types
    }

    /// `getRequestStatusForAuthorization` becomes `.shouldRequest` when new read types are added,
    /// even if the user has already granted previously-requested types (e.g. workouts).
    /// Keep the service connected when at least one key read type is already authorized.
    private var hasAnyReadAuthorization: Bool {
        let workoutAuthorized = healthStore.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
        let bodyMassAuthorized: Bool = {
            guard let bodyMass = HKObjectType.quantityType(forIdentifier: .bodyMass) else { return false }
            return healthStore.authorizationStatus(for: bodyMass) == .sharingAuthorized
        }()
        let heightAuthorized: Bool = {
            guard let height = HKObjectType.quantityType(forIdentifier: .height) else { return false }
            return healthStore.authorizationStatus(for: height) == .sharingAuthorized
        }()
        return workoutAuthorized || bodyMassAuthorized || heightAuthorized
    }
}
