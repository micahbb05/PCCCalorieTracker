// Calorie Tracker 2026

import Foundation
import CloudKit
import Security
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
            KnownDevice.remember(existing)
            return existing
        }

        // Moving between Xcode, TestFlight and App Store builds changes the vendor ID. This is still the same device,
        // unless its settings came from another one's backup, which leaves the keychain item behind.
        if let existing = defaults.string(forKey: deviceIDKey), !existing.isEmpty {
            switch KnownDevice.saved() {
            case .id(existing):
                defaults.set(currentVendorID, forKey: deviceVendorIDKey)
                return existing
            case .unreadable:
                return existing
            default:
                break
            }
        }

        let generated = UUID().uuidString
        defaults.set(generated, forKey: deviceIDKey)
        defaults.set(currentVendorID, forKey: deviceVendorIDKey)
        KnownDevice.remember(generated)
        return generated
    }

    /// The device's ID in the keychain, which never moves to another device.
    enum KnownDevice {
        enum Saved: Equatable { case id(String), missing, unreadable }

        private static var remembered: String?
        private static let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "sync-device",
            kSecAttrAccount as String: "device",
        ]

        static func saved() -> Saved {
            var query = query
            query[kSecReturnData as String] = true
            var item: CFTypeRef?
            switch SecItemCopyMatching(query as CFDictionary, &item) {
            case errSecSuccess: return (item as? Data).map { .id(String(decoding: $0, as: UTF8.self)) } ?? .missing
            case errSecItemNotFound: return .missing
            default: return .unreadable
            }
        }

        /// Asked for all the time, so the keychain is only used once per launch.
        static func remember(_ id: String) {
            guard remembered != id else { return }
            let attributes: [String: Any] = [
                kSecValueData as String: Data(id.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
            }
            if status == errSecSuccess { remembered = id }
        }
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
    /// What the primary adds to resting and activity, so others can split up its total. Nil from older versions.
    var burnAdjustment: BurnAdjustment? = nil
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

    /// Whether this is from before what the device already got from iCloud. iCloud only moves forward, so it's an old
    /// copy: TestFlight and Xcode builds don't share one, and neither do two iCloud accounts.
    func isOutdated(lastSeenProgressAt seen: Double) -> Bool {
        seen > 0 && (payload.progressUpdatedAt ?? 0) < seen - 1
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

    private let legacyRecordID = CKRecord.ID(recordName: "user-state")
    private let zoneID = CKRecordZone.ID(zoneName: "AppStateIncrementalV1", ownerName: CKCurrentUserDefaultName)
    private let recordType = "AppState"
    private let assetFieldName = "payloadAsset"
    private let updatedAtFieldName = "updatedAt"
    private let subscriptionID = "app-state-incremental-v1"
    private var headID: CKRecord.ID { CKRecord.ID(recordName: "head", zoneID: zoneID) }
    private var zoneReady = false
    private var subscriptionReady = false
    private var cachedChunks: [String: Data] = [:]
    private var cachedRecords: [String: CKRecord] = [:]
    private var cachedManifest: CloudSyncChunkManifest?
    private var cachedEnvelope: CloudSyncEnvelope?
    private var accountID: CKRecord.ID?
    private nonisolated struct DiskCache: Codable {
        let account: String
        let manifest: CloudSyncChunkManifest
        let chunks: [String: Data]
        let systemFields: [String: Data]
    }

    private var cacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("incremental-cloud-sync-v1.json")
    }
    // Actors are reentrant while awaiting CloudKit. Serialize whole transactions, not just individual calls.
    private var updating = false
    private var updateWaiters: [CheckedContinuation<Void, Never>] = []

    private nonisolated static var isCloudKitRuntimeAvailable: Bool {
#if targetEnvironment(simulator)
        false
#else
        true
#endif
    }

    private func acquireUpdate() async {
        if !updating { updating = true; return }
        await withCheckedContinuation { updateWaiters.append($0) }
    }

    private func releaseUpdate() {
        if updateWaiters.isEmpty { updating = false }
        else { updateWaiters.removeFirst().resume() }
    }

    /// Pull only changed sections; commit the changed sections and head in a single
    /// compare-and-swap transaction. The old snapshot is imported once, never deleted.
    func update(
        replacingUnreadable: Bool = false,
        _ makeEnvelope: @MainActor @Sendable (CloudSyncEnvelope?) throws -> CloudSyncEnvelope?
    ) async throws {
        await acquireUpdate()
        defer { releaseUpdate() }
        try Task.checkCancellation()
        for attempt in 0...3 {
            do {
                // Inside the loop, so a deleted zone is made again before retrying.
                let database = try await prepareDatabase()
                try await updateOnce(database, replacingUnreadable: replacingUnreadable, makeEnvelope)
                return
            } catch {
                let isZoneMissing = Self.isZoneMissing(error)
                if isZoneMissing {
                    zoneReady = false
                    subscriptionReady = false
                    clearCache()
                }
                guard attempt < 3, isZoneMissing || Self.isRetryableConflict(error) else { throw error }
                clearCache()
            }
        }
    }

    private func updateOnce(
        _ database: CKDatabase,
        replacingUnreadable: Bool,
        _ makeEnvelope: @MainActor @Sendable (CloudSyncEnvelope?) throws -> CloudSyncEnvelope?
    ) async throws {
        let head = try await recordIfPresent(headID, in: database)
        let manifest: CloudSyncChunkManifest?
        let current: CloudSyncEnvelope?
        if let head {
            manifest = try JSONDecoder().decode(CloudSyncChunkManifest.self, from: assetData(head))
            guard let manifest, manifest.version == CloudSyncChunkManifest.format else {
                throw CloudSyncChunks.Failure.unsupportedVersion
            }
            if cachedManifest == manifest, let cachedEnvelope {
                current = cachedEnvelope
            } else {
                try await loadChunks(manifest, database: database)
                // Never replace damaged incremental data with local data: other devices may have edited it.
                // Done here rather than on the main actor: a long history takes long enough to drop frames.
                let snapshot = try CloudSyncChunks.assemble(CloudSyncEnvelope.self, chunks: cachedChunks)
                cachedManifest = manifest
                cachedEnvelope = snapshot
                persistCache()
                current = snapshot
            }
        } else {
            manifest = nil
            clearCache()
            if let legacy = try await recordIfPresent(legacyRecordID, in: database) {
                do {
                    current = try legacyEnvelope(in: legacy)
                } catch let error as AppCloudSyncError {
                    // Only data that can never be read. A failed file read is thrown, and tried again next time.
                    guard replacingUnreadable else { throw error }
                    current = nil
                }
            } else {
                current = nil
            }
        }

        let proposed = try await makeEnvelope(current)
        // Even an unchanged legacy snapshot must be migrated on first successful sync.
        guard let envelope = proposed ?? (head == nil ? current : nil) else { return }
        let chunks = try CloudSyncChunks.split(envelope)
        let next = CloudSyncChunkManifest(chunks: chunks)
        let changed = next.changedKeys(comparedTo: manifest)
        let removed = next.removedKeys(comparedTo: manifest)
        guard head == nil || !changed.isEmpty || !removed.isEmpty else { return }

        var temporaryFiles: [URL] = []
        defer { for url in temporaryFiles { try? FileManager.default.removeItem(at: url) } }
        func setAsset(_ data: Data, on record: CKRecord) throws {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-sync-\(UUID().uuidString).json")
            try data.write(to: url, options: .atomic)
            temporaryFiles.append(url)
            record[assetFieldName] = CKAsset(fileURL: url)
            record[updatedAtFieldName] = envelope.updatedAt as NSNumber
        }

        var saves: [CKRecord] = []
        for key in changed.sorted() {
            let record = cachedRecords[key] ?? CKRecord(recordType: recordType, recordID: chunkID(key))
            try setAsset(chunks[key]!, on: record)
            saves.append(record)
        }
        let headToSave = head ?? CKRecord(recordType: recordType, recordID: headID)
        try setAsset(JSONEncoder().encode(next), on: headToSave)
        saves.append(headToSave)
        do {
            let result = try await database.modifyRecords(
                saving: saves, deleting: removed.map(chunkID),
                savePolicy: .ifServerRecordUnchanged, atomically: true
            )
            // The async API reports per-record failures separately from operation errors.
            let failures = result.saveResults.values.compactMap { result -> Error? in
                if case .failure(let error) = result { return error }; return nil
            } + result.deleteResults.values.compactMap { result -> Error? in
                if case .failure(let error) = result { return error }; return nil
            }
            if let error = failures.first(where: { Self.isRetryableConflict($0) }) ?? failures.first { throw error }
            for key in changed {
                guard let saved = result.saveResults[chunkID(key)] else { throw CloudSyncChunks.Failure.inconsistent }
                cachedRecords[key] = try saved.get()
            }
            for key in removed { cachedRecords.removeValue(forKey: key) }
            cachedChunks = chunks
            cachedManifest = next
            cachedEnvelope = envelope
            persistCache()
        } catch {
            // CKRecord is mutable; don't retain records carrying unsaved edits or temporary assets.
            clearCache()
            throw error
        }
    }

    private func clearCache() {
        cachedChunks.removeAll()
        cachedRecords.removeAll()
        cachedManifest = nil
        cachedEnvelope = nil
    }

    private func restoreCache(for user: CKRecord.ID) {
        guard let url = cacheURL,
              let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(DiskCache.self, from: data),
              cache.account == user.recordName,
              cache.manifest.validates(cache.chunks),
              Set(cache.systemFields.keys) == Set(cache.chunks.keys) else { return }
        var records: [String: CKRecord] = [:]
        for (key, fields) in cache.systemFields {
            guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: fields) else { return }
            decoder.requiresSecureCoding = true
            let record = CKRecord(coder: decoder)
            decoder.finishDecoding()
            guard let record, record.recordID == chunkID(key) else { return }
            records[key] = record
        }
        cachedChunks = cache.chunks
        cachedRecords = records
        cachedManifest = cache.manifest
    }

    private func persistCache() {
        guard let url = cacheURL, let user = accountID, let manifest = cachedManifest else { return }
        let fields = cachedRecords.mapValues { record in
            let encoder = NSKeyedArchiver(requiringSecureCoding: true)
            record.encodeSystemFields(with: encoder)
            encoder.finishEncoding()
            return encoder.encodedData
        }
        let cache = DiskCache(account: user.recordName, manifest: manifest, chunks: cachedChunks, systemFields: fields)
        // A cache is optional. Keep it outside backups and protected on a locked device.
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    private func chunkID(_ key: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "chunk-" + key, zoneID: zoneID)
    }

    private func loadChunks(_ manifest: CloudSyncChunkManifest, database: CKDatabase) async throws {
        let needed = manifest.digests.keys.filter { key in
            guard let data = cachedChunks[key], cachedRecords[key] != nil else { return true }
            return CloudSyncChunkManifest.digest(data) != manifest.digests[key]
        }
        if !needed.isEmpty {
            let results = try await database.records(for: needed.map(chunkID))
            for key in needed {
                guard let result = results[chunkID(key)] else { throw CloudSyncChunks.Failure.inconsistent }
                let record = try result.get()
                cachedChunks[key] = try assetData(record)
                cachedRecords[key] = record
            }
        }
        cachedChunks = cachedChunks.filter { manifest.digests[$0.key] != nil }
        cachedRecords = cachedRecords.filter { manifest.digests[$0.key] != nil }
        // Another device may have committed while we fetched. Retry from a new head.
        guard manifest.validates(cachedChunks) else { throw CloudSyncChunks.Failure.inconsistent }
    }

    private func assetData(_ record: CKRecord) throws -> Data {
        guard let fileURL = (record[assetFieldName] as? CKAsset)?.fileURL else {
            throw AppCloudSyncError.missingPayloadAsset
        }
        return try Data(contentsOf: fileURL)
    }

    private func legacyEnvelope(in record: CKRecord) throws -> CloudSyncEnvelope {
        let data = try assetData(record)
        do {
            return try JSONDecoder().decode(CloudSyncEnvelope.self, from: data)
        } catch {
            throw AppCloudSyncError.invalidPayload
        }
    }

    private func recordIfPresent(_ id: CKRecord.ID, in database: CKDatabase) async throws -> CKRecord? {
        do { return try await database.record(for: id) }
        catch let error as CKError where error.code == .unknownItem { return nil }
    }

    private nonisolated static func isRetryableConflict(_ error: Error) -> Bool {
        if case CloudSyncChunks.Failure.inconsistent = error { return true }
        guard let error = error as? CKError else { return false }
        if error.code == .serverRecordChanged || error.code == .unknownItem || error.code == .batchRequestFailed { return true }
        return error.partialErrorsByItemID?.values.contains(where: isRetryableConflict) == true
    }

    private nonisolated static func isZoneMissing(_ error: Error) -> Bool {
        guard let error = error as? CKError else { return false }
        if error.code == .zoneNotFound || error.code == .userDeletedZone { return true }
        return error.partialErrorsByItemID?.values.contains(where: isZoneMissing) == true
    }

    private func prepareDatabase() async throws -> CKDatabase {
        _ = try await requireCloudAccountAvailable()
        let container = CKContainer(identifier: Self.containerIdentifier)
        let user = try await container.userRecordID()
        if accountID != user {
            accountID = user
            zoneReady = false
            subscriptionReady = false
            clearCache()
            restoreCache(for: user)
        }
        let database = container.privateCloudDatabase
        if !zoneReady {
            do { _ = try await database.recordZone(for: zoneID) }
            catch let error as CKError where Self.isZoneMissing(error) || error.code == .unknownItem {
                _ = try await database.save(CKRecordZone(zoneID: zoneID))
            }
            zoneReady = true
        }
        return database
    }

    func ensureSubscription() async throws {
        await acquireUpdate()
        defer { releaseUpdate() }
        let database = try await prepareDatabase()
        guard !subscriptionReady else { return }
        do { _ = try await database.subscription(for: subscriptionID) }
        catch let error as CKError where error.code == .unknownItem {
            let subscription = CKRecordZoneSubscription(zoneID: zoneID, subscriptionID: subscriptionID)
            let notificationInfo = CKSubscription.NotificationInfo()
            notificationInfo.shouldSendContentAvailable = true
            subscription.notificationInfo = notificationInfo
            _ = try await database.save(subscription)
        }
        subscriptionReady = true
    }

    nonisolated static func isAppStateChangeNotification(userInfo: [AnyHashable: Any]) -> Bool {
        guard let notification = CKNotification(fromRemoteNotificationDictionary: userInfo) else { return false }
        return notification.subscriptionID == "app-state-incremental-v1"
            || notification.subscriptionID == "app-state-private-changes"
    }

    private func requireCloudKitRuntimeAvailable() throws {
        guard Self.isCloudKitRuntimeAvailable else {
            throw AppCloudSyncError.cloudKitUnavailable
        }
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

}
