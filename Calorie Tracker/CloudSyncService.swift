// Calorie Tracker 2026

import Foundation
import CloudKit
import UIKit

enum AppDeviceIdentity {
    static let deviceIDKey = "localHealthSourceDeviceID"
    static let deviceVendorIDKey = "localHealthSourceVendorID"

    static func currentDeviceID(defaults: UserDefaults = .standard) -> String {
        let currentVendorID = UIDevice.current.identifierForVendor?.uuidString ?? ""
        let storedVendorID = defaults.string(forKey: deviceVendorIDKey) ?? ""

        if
            let existing = defaults.string(forKey: deviceIDKey),
            !existing.isEmpty,
            currentVendorID.isEmpty
        {
            return existing
        }

        if
            let existing = defaults.string(forKey: deviceIDKey),
            !existing.isEmpty,
            !currentVendorID.isEmpty,
            storedVendorID == currentVendorID
        {
            return existing
        }

        let generated = UUID().uuidString
        defaults.set(generated, forKey: deviceIDKey)
        defaults.set(currentVendorID, forKey: deviceVendorIDKey)
        return generated
    }

    /// Any kind of device can be primary. Until one is recorded, as on the first device set up, this one is.
    static func isPrimary(_ deviceID: String, primaryID: String, legacyPrimaryID: String) -> Bool {
        let owner = primaryID.isEmpty ? legacyPrimaryID : primaryID
        return owner.isEmpty || owner == deviceID
    }

    /// The same rule from saved settings, for code that runs without the app's screens.
    static func isPrimary(defaults: UserDefaults = .standard) -> Bool {
        isPrimary(
            currentDeviceID(defaults: defaults),
            primaryID: defaults.string(forKey: "primaryHealthSourceDeviceID") ?? "",
            legacyPrimaryID: defaults.string(forKey: "syncedHealthSourceDeviceID") ?? ""
        )
    }
}

struct CloudSyncPayload: Codable, Equatable, Sendable {
    let hasCompletedOnboarding: Bool
    let deficitCalories: Int
    let useWeekendDeficit: Bool
    let weekendDeficitCalories: Int
    let goalTypeRaw: String
    let surplusCalories: Int
    let fixedGoalCalories: Int?
    let dailyGoalTypeArchiveData: String
    let proteinGoal: Int
    let mealEntriesData: String
    let trackedNutrientsData: String
    let nutrientGoalsData: String
    let lastCentralDayIdentifier: String
    let selectedAppIconChoiceRaw: String
    let dailyEntryArchiveData: String
    let dailyCalorieGoalArchiveData: String
    let dailyBurnedCalorieArchiveData: String
    let dailyExerciseArchiveData: String
    let venueMenusData: String
    let venueMenuSignaturesData: String
    let quickAddFoodsData: String
    let useAIBaseServings: Bool
    let aiPortionMeasurementPreferenceRaw: String?
    let calibrationStateData: String?
    let calorieBalanceStateData: String?
    let healthWeighInsData: String?
    let syncedHealthProfileData: String?
    let syncedTodayWorkoutsData: String?
    let syncedHealthSourceDeviceTypeRaw: String?
    let syncedHealthSourceDeviceID: String?
    var primaryHealthSourceDeviceID: String?
    var primaryHealthSourceDeviceTypeRaw: String?
    let caloriePlanningModeRaw: String?
    let weightGoalStateData: String?
    let bmrSourceRaw: String?
    let manualBMRCalories: Int?
    let manualProfileAge: Int?
    let manualProfileSexRaw: String?
    let manualProfileHeightFeet: Int?
    let manualProfileHeightInches: Int?
    let manualProfileWeightPounds: Int?
    let recipesData: String?
    /// What was edited or deleted, and when. See `SyncMerge`.
    let syncMarksData: String?
    /// Each day under both adjustment methods, so reinstalling doesn't lose it.
    var adjustmentLedgerData: String?
    /// Nutrient goals used before. See `NutrientGoalHistory`.
    var nutrientGoalHistoryData: String?
    /// The weekdays with their own goal. Nil from older versions, which only knew the weekend.
    var differentGoalDays: Int?
    /// Empty when nothing is being saved up, and nil from older versions.
    var saveUpPlanData: String?
    /// Empty when there has been no break, and nil from older versions.
    var breakPlanData: String?
    /// Corrected workouts from Health. See `HealthWorkoutChanges`.
    var healthWorkoutChangesData: String?
    /// See `ProteinByWeight`. Zero for a fixed goal, and nil from older versions.
    var proteinPerPound: Int?
    /// The theme, and light or dark. Nil from older versions.
    var look: CanopyLook?
    var progressUpdatedAt: Double? = nil
    var weightPlanPreferences: SyncedWeightPlanPreferences? = nil
    /// An `AdjustmentMode`. Nil from older versions.
    var adjustmentMode: String? = nil
    /// See `SharingAnswers`. Nil until a question is answered, and from older versions.
    var sharingAnswers: [String: SharingAnswer]? = nil
}

struct SyncedWeightPlanPreferences: Codable, Equatable, Sendable {
    let weeklyRateFraction: Double
    let weeklyChangePounds: Double?
    let activityLevel: TDEEActivityLevel

    init(_ state: WeightGoalState) {
        weeklyRateFraction = state.weeklyRateFraction
        weeklyChangePounds = state.weeklyChangePounds
        activityLevel = state.activityLevel
    }

    func apply(to state: inout WeightGoalState) {
        state.weeklyRateFraction = weeklyRateFraction
        state.weeklyChangePounds = weeklyChangePounds
        state.activityLevel = activityLevel
    }
}

enum CloudSyncOriginDeviceType: String, Codable, Sendable {
    case iphone
    case ipad
    case mac
    case unknown
}

struct CloudSyncEnvelope: Codable, Sendable {
    let updatedAt: Double
    let payload: CloudSyncPayload
    let storageVersion: Int
    let originDeviceType: CloudSyncOriginDeviceType
    let originDeviceID: String?

    private enum CodingKeys: String, CodingKey {
        case updatedAt
        case payload
        case storageVersion
        case originDeviceType
        case originDeviceID
    }

    init(
        updatedAt: Double,
        payload: CloudSyncPayload,
        storageVersion: Int = 2,
        originDeviceType: CloudSyncOriginDeviceType = .unknown,
        originDeviceID: String? = nil
    ) {
        self.updatedAt = updatedAt
        self.payload = payload
        self.storageVersion = storageVersion
        self.originDeviceType = originDeviceType
        self.originDeviceID = originDeviceID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = try container.decode(Double.self, forKey: .updatedAt)
        payload = try container.decode(CloudSyncPayload.self, forKey: .payload)
        storageVersion = try container.decodeIfPresent(Int.self, forKey: .storageVersion) ?? 1
        originDeviceType = try container.decodeIfPresent(CloudSyncOriginDeviceType.self, forKey: .originDeviceType) ?? .unknown
        originDeviceID = try container.decodeIfPresent(String.self, forKey: .originDeviceID)
    }

    /// Data without a primary belongs to the device that saved it, so one just added can't replace its goals.
    var primaryDevice: (id: String, typeRaw: String?)? {
        let owners = [
            (payload.primaryHealthSourceDeviceID, payload.primaryHealthSourceDeviceTypeRaw),
            (payload.syncedHealthSourceDeviceID, payload.syncedHealthSourceDeviceTypeRaw),
            (originDeviceID, originDeviceType.rawValue)
        ]
        for case let (id?, typeRaw) in owners where !id.isEmpty { return (id, typeRaw) }
        return nil
    }
}

enum CloudSyncStatusLevel: Equatable {
    case checking
    case uploading
    case synced
    case warning
    case error
}

enum CloudSyncTrigger {
    case launch
    case foreground
    case timer
    case push
    case manual
}

enum AppCloudSyncError: LocalizedError {
    case accountUnavailable(CKAccountStatus)
    case cloudKitUnavailable
    case missingPayloadAsset
    case invalidPayload

    var errorDescription: String? {
        switch self {
        case let .accountUnavailable(status):
            switch status {
            case .available:
                return nil
            case .noAccount:
                return "Sign into iCloud on both devices to sync your data."
            case .restricted:
                return "iCloud sync is restricted on this device."
            case .couldNotDetermine:
                return "This device could not determine your iCloud availability."
            case .temporarilyUnavailable:
                return "iCloud is temporarily unavailable. Try again in a moment."
            @unknown default:
                return "iCloud sync is unavailable on this device."
            }
        case .cloudKitUnavailable:
            return "iCloud sync is unavailable in this simulator session."
        case .missingPayloadAsset:
            return "The synced record is missing its payload."
        case .invalidPayload:
            return "The synced payload could not be decoded."
        }
    }
}

actor AppCloudSyncService {
    static let shared = AppCloudSyncService()
    static let containerIdentifier = "iCloud.Micah.Calorie-Tracker"

    private let recordID = CKRecord.ID(recordName: "user-state")
    private let recordType = "AppState"
    private let assetFieldName = "payloadAsset"
    private let updatedAtFieldName = "updatedAt"
    private let subscriptionID = "app-state-private-changes"

    private nonisolated static var isCloudKitRuntimeAvailable: Bool {
#if targetEnvironment(simulator)
        false
#else
        true
#endif
    }

    /// Reads the synced data and saves what `makeEnvelope` returns for it, or nothing when that is nil. If another
    /// device saves in between, its data is read and combined again rather than overwritten.
    func update(
        replacingUnreadable: Bool = false,
        _ makeEnvelope: @MainActor @Sendable (CloudSyncEnvelope?) throws -> CloudSyncEnvelope?
    ) async throws {
        _ = try await requireCloudAccountAvailable()

        var attemptsRemaining = 3
        while true {
            var record = CKRecord(recordType: recordType, recordID: recordID)
            var current: CloudSyncEnvelope?
            do {
                record = try await fetchRecord()
                do {
                    current = try envelope(in: record)
                } catch let error as AppCloudSyncError {
                    guard replacingUnreadable else { throw error }
                }
            } catch let error as CKError where error.code == .unknownItem {
                // Nothing has been synced yet, so the new record is saved.
            }

            guard let envelope = try await makeEnvelope(current) else { return }

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("cloud-sync-\(UUID().uuidString).json")
            try JSONEncoder().encode(envelope).write(to: tempURL, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            record[assetFieldName] = CKAsset(fileURL: tempURL)
            record[updatedAtFieldName] = envelope.updatedAt as NSNumber

            do {
                _ = try await saveRecord(record)
                return
            } catch let error as CKError where error.code == .serverRecordChanged && attemptsRemaining > 0 {
                attemptsRemaining -= 1
            }
        }
    }

    private func envelope(in record: CKRecord) throws -> CloudSyncEnvelope {
        guard let fileURL = (record[assetFieldName] as? CKAsset)?.fileURL else {
            throw AppCloudSyncError.missingPayloadAsset
        }
        let data = try Data(contentsOf: fileURL)
        do {
            return try JSONDecoder().decode(CloudSyncEnvelope.self, from: data)
        } catch {
            throw AppCloudSyncError.invalidPayload
        }
    }

    func ensureSubscription() async throws {
        _ = try await requireCloudAccountAvailable()

        do {
            _ = try await fetchSubscription()
        } catch let error as CKError where error.code == .unknownItem {
            let subscription = CKDatabaseSubscription(subscriptionID: subscriptionID)
            let notificationInfo = CKSubscription.NotificationInfo()
            notificationInfo.shouldSendContentAvailable = true
            subscription.notificationInfo = notificationInfo
            _ = try await saveSubscription(subscription)
        }
    }

    nonisolated static func isAppStateChangeNotification(userInfo: [AnyHashable: Any]) -> Bool {
        guard let notification = CKNotification(fromRemoteNotificationDictionary: userInfo) else {
            return false
        }

        return notification.subscriptionID == "app-state-private-changes"
    }

    private func requireCloudKitRuntimeAvailable() throws {
        guard Self.isCloudKitRuntimeAvailable else {
            throw AppCloudSyncError.cloudKitUnavailable
        }
    }

    private func privateCloudDatabase() throws -> CKDatabase {
        try requireCloudKitRuntimeAvailable()
        return CKContainer(identifier: Self.containerIdentifier).privateCloudDatabase
    }

    private func cloudAccountStatus() async throws -> CKAccountStatus {
        try requireCloudKitRuntimeAvailable()
        let status: CKAccountStatus = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CKAccountStatus, Error>) in
            CKContainer(identifier: Self.containerIdentifier).accountStatus { status, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: status)
                }
            }
        }

        return status
    }

    private func requireCloudAccountAvailable() async throws -> CKAccountStatus {
        let status = try await cloudAccountStatus()
        guard status == .available else {
            throw AppCloudSyncError.accountUnavailable(status)
        }
        return status
    }

    private func fetchRecord() async throws -> CKRecord {
        let database = try privateCloudDatabase()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CKRecord, Error>) in
            database.fetch(withRecordID: recordID) { record, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let record {
                    continuation.resume(returning: record)
                } else {
                    continuation.resume(throwing: CKError(.unknownItem))
                }
            }
        }
    }

    private func saveRecord(_ record: CKRecord) async throws -> CKRecord {
        let database = try privateCloudDatabase()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CKRecord, Error>) in
            database.save(record) { savedRecord, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let savedRecord {
                    continuation.resume(returning: savedRecord)
                } else {
                    continuation.resume(throwing: CKError(.internalError))
                }
            }
        }
    }

    private func fetchSubscription() async throws -> CKSubscription {
        let database = try privateCloudDatabase()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CKSubscription, Error>) in
            database.fetch(withSubscriptionID: subscriptionID) { subscription, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let subscription {
                    continuation.resume(returning: subscription)
                } else {
                    continuation.resume(throwing: CKError(.unknownItem))
                }
            }
        }
    }

    private func saveSubscription(_ subscription: CKSubscription) async throws -> CKSubscription {
        let database = try privateCloudDatabase()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CKSubscription, Error>) in
            database.save(subscription) { savedSubscription, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let savedSubscription {
                    continuation.resume(returning: savedSubscription)
                } else {
                    continuation.resume(throwing: CKError(.internalError))
                }
            }
        }
    }
}
