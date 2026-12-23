// Calorie Tracker 2026

import SwiftUI
import CloudKit

extension ContentView {

    func setCloudSyncStatus(
        level: CloudSyncStatusLevel,
        title: String,
        detail: String,
        markSuccessAt: Date? = nil
    ) {
        cloudSyncStatus.level = level
        cloudSyncStatus.title = title
        cloudSyncStatus.detail = detail
        if let markSuccessAt {
            cloudSyncStatus.lastSuccessAt = markSuccessAt
        }
    }

    func cloudSyncProgressDetail(for trigger: CloudSyncTrigger) -> String {
        switch trigger {
        case .launch:
            return "Checking iCloud for the latest data from your other devices."
        case .foreground:
            return "Refreshing iCloud data after the app became active."
        case .timer:
            return "Refreshing iCloud data in the background while the app is open."
        case .push:
            return "A CloudKit change arrived, so the app is pulling the newest data now."
        case .manual:
            return "Retrying iCloud sync now."
        }
    }

    func cloudSyncSuccessDetail(for trigger: CloudSyncTrigger, fallbackDetail: String? = nil) -> String {
        if let fallbackDetail, !fallbackDetail.isEmpty {
            return fallbackDetail
        }

        switch trigger {
        case .launch:
            return "This device finished its launch-time iCloud sync check."
        case .foreground:
            return "This device pulled the latest iCloud data after becoming active."
        case .timer:
            return "This device refreshed from iCloud while the app stayed open."
        case .push:
            return "A CloudKit push was received and the latest data was applied."
        case .manual:
            return "This device completed a manual iCloud sync refresh."
        }
    }

    func cloudSyncStatusPresentation(for error: Error) -> (CloudSyncStatusLevel, String, String) {
        if let syncError = error as? AppCloudSyncError {
            switch syncError {
            case .accountUnavailable(.noAccount):
                return (
                    .warning,
                    "iCloud sync is off",
                    "Sign into the same iCloud account on both devices, then reopen the app."
                )
            case let .accountUnavailable(status):
                return (
                    .warning,
                    "iCloud sync is unavailable",
                    AppCloudSyncError.accountUnavailable(status).errorDescription ?? "This device cannot reach iCloud right now."
                )
            case .cloudKitUnavailable:
                return (
                    .warning,
                    "iCloud sync unavailable in simulator",
                    "CloudKit sync is disabled for this simulator session. On-device sync remains available on physical iPhone and iPad hardware."
                )
            case .missingPayloadAsset:
                return (
                    .error,
                    "Synced data is incomplete",
                    "The CloudKit record exists but its payload is missing. Re-sync from another device may be required."
                )
            case .invalidPayload:
                return (
                    .error,
                    "Synced data could not be read",
                    "The CloudKit payload could not be decoded on this device."
                )
            }
        }

        if let ckError = error as? CKError {
            switch ckError.code {
            case .notAuthenticated:
                return (
                    .warning,
                    "iCloud sign-in is required",
                    "Sign into iCloud on this device, then open the app again."
                )
            case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy:
                return (
                    .warning,
                    "iCloud sync is temporarily unavailable",
                    ckError.localizedDescription
                )
            default:
                return (
                    .error,
                    "iCloud sync failed",
                    ckError.localizedDescription
                )
            }
        }

        return (
            .error,
            "iCloud sync failed",
            error.localizedDescription
        )
    }

    func updateCloudSyncStatusAfterFailure(_ error: Error) {
        let presentation = cloudSyncStatusPresentation(for: error)
        setCloudSyncStatus(level: presentation.0, title: presentation.1, detail: presentation.2)
    }

    func handleCloudSyncPayloadChange(oldPayload: CloudSyncPayload, newPayload: CloudSyncPayload) {
        guard hasBootstrappedCloudSync, !isApplyingCloudSync, oldPayload != newPayload else { return }
        // This also runs after data arrives from iCloud, which must not be sent straight back. A waiting
        // upload still has to be replaced, even when the newest change undid the one it carries.
        guard cloudSyncUploadTask != nil || newPayload != cloudSyncStatus.lastSyncedPayload else { return }
        scheduleCloudSyncUpload(for: newPayload)
    }

    func scheduleCloudSyncUpload(for payload: CloudSyncPayload) {
        let timestamp = Date().timeIntervalSince1970
        cloudSyncLocalModifiedAt = timestamp
        cloudSyncUploadTask?.cancel()
        cloudSyncStatus.isInFlight = true
        setCloudSyncStatus(
            level: .uploading,
            title: "Uploading to iCloud",
            detail: "Sending your latest changes so other devices can pick them up."
        )
        cloudSyncUploadTask = Task {
            do {
                try await Task.sleep(for: .seconds(1.0))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            do {
                try await AppCloudSyncService.shared.saveEnvelope(
                    CloudSyncEnvelope(
                        updatedAt: timestamp,
                        payload: payload,
                        storageVersion: Self.cloudSyncStorageVersion,
                        originDeviceType: currentCloudOriginDeviceType,
                        originDeviceID: currentHealthSourceDeviceID
                    )
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    cloudSyncUploadTask = nil
                    cloudSyncStatus.lastSyncedPayload = payload
                    cloudSyncStatus.isInFlight = false
                    setCloudSyncStatus(
                        level: .synced,
                        title: "iCloud sync is working",
                        detail: "Your latest changes were uploaded to iCloud.",
                        markSuccessAt: Date(timeIntervalSince1970: timestamp)
                    )
                }
            } catch {
                // Replaced by a newer upload, which reports its own result.
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    cloudSyncUploadTask = nil
                    cloudSyncStatus.isInFlight = false
                    updateCloudSyncStatusAfterFailure(error)
                }
            }
        }
    }

    func mergedCloudSyncPayload(
        primary: CloudSyncPayload,
        secondary: CloudSyncPayload,
        primaryDeviceType: CloudSyncOriginDeviceType,
        secondaryDeviceType: CloudSyncOriginDeviceType,
        primaryDeviceID: String?,
        secondaryDeviceID: String?
    ) -> CloudSyncPayload {
        let primaryIsPhone = primaryDeviceType == .iphone
        let secondaryIsPhone = secondaryDeviceType == .iphone
        let preferredSecondaryDayIdentifiers: Set<String>
        let selectedPrimaryHealthSourceID = preferredNonEmptyString(
            primary.primaryHealthSourceDeviceID,
            fallback: secondary.primaryHealthSourceDeviceID
        )
        let secondaryIsSelectedPrimaryHealthSource =
            selectedPrimaryHealthSourceID?.isEmpty == false
            && secondaryDeviceID == selectedPrimaryHealthSourceID
            && primaryDeviceID != selectedPrimaryHealthSourceID

        if secondaryIsSelectedPrimaryHealthSource || (primaryIsPhone != secondaryIsPhone && secondaryIsPhone) {
            preferredSecondaryDayIdentifiers = Set(
                [todayDayIdentifier, primary.lastCentralDayIdentifier, secondary.lastCentralDayIdentifier]
                    .filter { !$0.isEmpty }
            )
        } else {
            preferredSecondaryDayIdentifiers = []
        }

        let mergedEntryArchiveData = mergedMealEntryArchiveData(
            primaryData: primary.dailyEntryArchiveData,
            secondaryData: secondary.dailyEntryArchiveData,
            preferSecondaryDayIdentifiers: preferredSecondaryDayIdentifiers
        )
        let mergedExerciseArchiveData = mergedExerciseArchiveData(
            primaryData: primary.dailyExerciseArchiveData,
            secondaryData: secondary.dailyExerciseArchiveData,
            preferSecondaryDayIdentifiers: preferredSecondaryDayIdentifiers
        )
        let mergedGoalArchiveData = mergedIntegerArchiveData(
            primaryData: primary.dailyCalorieGoalArchiveData,
            secondaryData: secondary.dailyCalorieGoalArchiveData,
            preferSecondaryDayIdentifiers: preferredSecondaryDayIdentifiers
        )
        let mergedBurnedArchiveData = mergedIntegerArchiveData(
            primaryData: primary.dailyBurnedCalorieArchiveData,
            secondaryData: secondary.dailyBurnedCalorieArchiveData,
            preferSecondaryDayIdentifiers: preferredSecondaryDayIdentifiers
        )
        let mergedGoalTypeArchiveData = mergedStringArchiveData(
            primaryData: primary.dailyGoalTypeArchiveData,
            secondaryData: secondary.dailyGoalTypeArchiveData,
            preferSecondaryDayIdentifiers: preferredSecondaryDayIdentifiers
        )
        let mergedHealthWeighInsData = mergedHealthWeighInsData(
            primaryData: primary.healthWeighInsData,
            secondaryData: secondary.healthWeighInsData
        )
        let resolvedPrimaryHealthSource = mergedPrimaryHealthSource(
            primary: primary,
            secondary: secondary,
            primaryDeviceType: primaryDeviceType,
            secondaryDeviceType: secondaryDeviceType,
            primaryDeviceID: primaryDeviceID,
            secondaryDeviceID: secondaryDeviceID
        )
        return CloudSyncPayload(
            hasCompletedOnboarding: primary.hasCompletedOnboarding || secondary.hasCompletedOnboarding,
            deficitCalories: primary.deficitCalories,
            useWeekendDeficit: primary.useWeekendDeficit,
            weekendDeficitCalories: primary.weekendDeficitCalories,
            goalTypeRaw: primary.goalTypeRaw,
            surplusCalories: primary.surplusCalories,
            fixedGoalCalories: primary.fixedGoalCalories,
            dailyGoalTypeArchiveData: mergedGoalTypeArchiveData,
            proteinGoal: primary.proteinGoal,
            mealEntriesData: mergedTodayEntriesData(
                todayIdentifier: todayDayIdentifier,
                archiveData: mergedEntryArchiveData,
                fallback: preferredNonEmptyString(primary.mealEntriesData, fallback: secondary.mealEntriesData)
            ),
            trackedNutrientsData: preferredNonEmptyString(primary.trackedNutrientsData, fallback: secondary.trackedNutrientsData),
            nutrientGoalsData: preferredNonEmptyString(primary.nutrientGoalsData, fallback: secondary.nutrientGoalsData),
            lastCentralDayIdentifier: max(primary.lastCentralDayIdentifier, secondary.lastCentralDayIdentifier),
            selectedAppIconChoiceRaw: primary.selectedAppIconChoiceRaw,
            dailyEntryArchiveData: mergedEntryArchiveData,
            dailyCalorieGoalArchiveData: mergedGoalArchiveData,
            dailyBurnedCalorieArchiveData: mergedBurnedArchiveData,
            dailyExerciseArchiveData: mergedExerciseArchiveData,
            venueMenusData: preferredNonEmptyString(primary.venueMenusData, fallback: secondary.venueMenusData),
            venueMenuSignaturesData: preferredNonEmptyString(primary.venueMenuSignaturesData, fallback: secondary.venueMenuSignaturesData),
            quickAddFoodsData: preferredNonEmptyString(primary.quickAddFoodsData, fallback: secondary.quickAddFoodsData),
            useAIBaseServings: primary.useAIBaseServings,
            aiPortionMeasurementPreferenceRaw: primary.aiPortionMeasurementPreferenceRaw,
            calibrationStateData: preferredNonEmptyString(primary.calibrationStateData, fallback: secondary.calibrationStateData),
            calorieBalanceStateData: mergedCalorieBalanceData(primary.calorieBalanceStateData, secondary.calorieBalanceStateData),
            healthWeighInsData: mergedHealthWeighInsData,
            syncedHealthProfileData: preferredNonEmptyString(primary.syncedHealthProfileData, fallback: secondary.syncedHealthProfileData),
            syncedTodayWorkoutsData: preferredNonEmptyString(primary.syncedTodayWorkoutsData, fallback: secondary.syncedTodayWorkoutsData),
            syncedHealthSourceDeviceTypeRaw: preferredNonEmptyString(
                primary.syncedHealthSourceDeviceTypeRaw,
                fallback: secondary.syncedHealthSourceDeviceTypeRaw
            ),
            syncedHealthSourceDeviceID: preferredNonEmptyString(
                primary.syncedHealthSourceDeviceID,
                fallback: secondary.syncedHealthSourceDeviceID
            ),
            primaryHealthSourceDeviceID: resolvedPrimaryHealthSource.id,
            primaryHealthSourceDeviceTypeRaw: resolvedPrimaryHealthSource.typeRaw,
            caloriePlanningModeRaw: preferredNonEmptyString(primary.caloriePlanningModeRaw, fallback: secondary.caloriePlanningModeRaw),
            weightGoalStateData: preferredNonEmptyString(primary.weightGoalStateData, fallback: secondary.weightGoalStateData),
            bmrSourceRaw: preferredNonEmptyString(primary.bmrSourceRaw, fallback: secondary.bmrSourceRaw),
            manualBMRCalories: primary.manualBMRCalories ?? secondary.manualBMRCalories,
            manualProfileAge: primary.manualProfileAge ?? secondary.manualProfileAge,
            manualProfileSexRaw: preferredNonEmptyString(primary.manualProfileSexRaw, fallback: secondary.manualProfileSexRaw),
            manualProfileHeightFeet: primary.manualProfileHeightFeet ?? secondary.manualProfileHeightFeet,
            manualProfileHeightInches: primary.manualProfileHeightInches ?? secondary.manualProfileHeightInches,
            manualProfileWeightPounds: primary.manualProfileWeightPounds ?? secondary.manualProfileWeightPounds
        )
    }

    func mergedCalorieBalanceData(_ primaryData: String?, _ secondaryData: String?) -> String? {
        guard let primaryData, let secondaryData,
              let primary = decodedArchive(primaryData, as: CalorieBalanceState.self),
              let secondary = decodedArchive(secondaryData, as: CalorieBalanceState.self)
        else { return preferredNonEmptyString(primaryData, fallback: secondaryData) }
        return CalorieBalanceState.moreCurrent(primary: primary, secondary: secondary) == primary
            ? primaryData
            : secondaryData
    }

    func preferredNonEmptyString(_ primary: String?, fallback: String?) -> String? {
        guard let primary, !primary.isEmpty else { return fallback?.isEmpty == false ? fallback : nil }
        return primary
    }

    func preferredNonEmptyString(_ primary: String, fallback: String) -> String {
        primary.isEmpty ? fallback : primary
    }

    func ensureExplicitPrimaryHealthSourceForNewCloudAccount() {
        guard storedPrimaryHealthSourceDeviceID.isEmpty, storedSyncedHealthSourceDeviceID.isEmpty else {
            return
        }

        let deviceID = currentHealthSourceDeviceID
        storedPrimaryHealthSourceDeviceID = deviceID
        storedPrimaryHealthSourceDeviceTypeRaw = currentCloudOriginDeviceType.rawValue
        storedSyncedHealthSourceDeviceID = deviceID
        storedSyncedHealthSourceDeviceTypeRaw = currentCloudOriginDeviceType.rawValue
        persistStateSnapshot()
    }

    func mergedPrimaryHealthSource(
        primary: CloudSyncPayload,
        secondary: CloudSyncPayload,
        primaryDeviceType: CloudSyncOriginDeviceType,
        secondaryDeviceType: CloudSyncOriginDeviceType,
        primaryDeviceID: String?,
        secondaryDeviceID: String?
    ) -> (id: String?, typeRaw: String?) {
        if let id = preferredNonEmptyString(primary.primaryHealthSourceDeviceID, fallback: secondary.primaryHealthSourceDeviceID) {
            let typeRaw = preferredNonEmptyString(primary.primaryHealthSourceDeviceTypeRaw, fallback: secondary.primaryHealthSourceDeviceTypeRaw)
            return (id, typeRaw)
        }

        if let id = preferredNonEmptyString(primary.syncedHealthSourceDeviceID, fallback: secondary.syncedHealthSourceDeviceID) {
            let typeRaw = preferredNonEmptyString(primary.syncedHealthSourceDeviceTypeRaw, fallback: secondary.syncedHealthSourceDeviceTypeRaw)
            return (id, typeRaw)
        }

        if primaryDeviceType == .iphone, let primaryDeviceID, !primaryDeviceID.isEmpty {
            return (primaryDeviceID, primaryDeviceType.rawValue)
        }

        if secondaryDeviceType == .iphone, let secondaryDeviceID, !secondaryDeviceID.isEmpty {
            return (secondaryDeviceID, secondaryDeviceType.rawValue)
        }

        return (nil, nil)
    }

    func mergedMealEntryArchiveData(
        primaryData: String,
        secondaryData: String,
        preferSecondaryDayIdentifiers: Set<String>
    ) -> String {
        guard
            let primaryArchive = decodedArchive(primaryData, as: [String: [MealEntry]].self),
            let secondaryArchive = decodedArchive(secondaryData, as: [String: [MealEntry]].self)
        else {
            return primaryData
        }

        var merged = secondaryArchive
        for (dayIdentifier, primaryEntries) in primaryArchive {
            let secondaryEntries = secondaryArchive[dayIdentifier] ?? []
            merged[dayIdentifier] = preferSecondaryDayIdentifiers.contains(dayIdentifier)
                ? mergedMealEntries(primary: primaryEntries, secondary: secondaryEntries)
                : mergedMealEntries(primary: secondaryEntries, secondary: primaryEntries)
        }

        return encodedArchive(merged, fallback: primaryData)
    }

    func mergedTodayEntriesData(todayIdentifier: String, archiveData: String, fallback: String) -> String {
        guard let archive = decodedArchive(archiveData, as: [String: [MealEntry]].self) else {
            return fallback
        }
        let entries = archive[todayIdentifier] ?? []
        return encodedArchive(entries, fallback: fallback)
    }

    func mergedExerciseArchiveData(
        primaryData: String,
        secondaryData: String,
        preferSecondaryDayIdentifiers: Set<String>
    ) -> String {
        guard
            let primaryArchive = decodedArchive(primaryData, as: [String: [ExerciseEntry]].self),
            let secondaryArchive = decodedArchive(secondaryData, as: [String: [ExerciseEntry]].self)
        else {
            return primaryData
        }

        var merged = secondaryArchive
        for (dayIdentifier, primaryEntries) in primaryArchive {
            let secondaryEntries = secondaryArchive[dayIdentifier] ?? []
            merged[dayIdentifier] = preferSecondaryDayIdentifiers.contains(dayIdentifier)
                ? mergedExerciseEntriesForCloud(primary: primaryEntries, secondary: secondaryEntries)
                : mergedExerciseEntriesForCloud(primary: secondaryEntries, secondary: primaryEntries)
        }

        return encodedArchive(merged, fallback: primaryData)
    }

    func mergedIntegerArchiveData(
        primaryData: String,
        secondaryData: String,
        preferSecondaryDayIdentifiers: Set<String>
    ) -> String {
        guard
            let primaryArchive = decodedArchive(primaryData, as: [String: Int].self),
            let secondaryArchive = decodedArchive(secondaryData, as: [String: Int].self)
        else {
            return primaryData
        }

        var merged = secondaryArchive
        for (dayIdentifier, primaryValue) in primaryArchive {
            merged[dayIdentifier] = preferSecondaryDayIdentifiers.contains(dayIdentifier)
                ? (secondaryArchive[dayIdentifier] ?? primaryValue)
                : primaryValue
        }
        return encodedArchive(merged, fallback: primaryData)
    }

    func mergedStringArchiveData(
        primaryData: String,
        secondaryData: String,
        preferSecondaryDayIdentifiers: Set<String>
    ) -> String {
        guard
            let primaryArchive = decodedArchive(primaryData, as: [String: String].self),
            let secondaryArchive = decodedArchive(secondaryData, as: [String: String].self)
        else {
            return primaryData
        }

        var merged = secondaryArchive
        for (dayIdentifier, primaryValue) in primaryArchive {
            merged[dayIdentifier] = preferSecondaryDayIdentifiers.contains(dayIdentifier)
                ? (secondaryArchive[dayIdentifier] ?? primaryValue)
                : primaryValue
        }
        return encodedArchive(merged, fallback: primaryData)
    }

    func mergedHealthWeighInsData(primaryData: String?, secondaryData: String?) -> String? {
        guard
            let primaryData,
            let secondaryData,
            let primaryWeighIns = decodedArchive(primaryData, as: [HealthWeighInDay].self),
            let secondaryWeighIns = decodedArchive(secondaryData, as: [HealthWeighInDay].self)
        else {
            return preferredNonEmptyString(primaryData, fallback: secondaryData)
        }

        var mergedByDay = Dictionary(uniqueKeysWithValues: secondaryWeighIns.map { ($0.dayIdentifier, $0) })
        for weighIn in primaryWeighIns {
            mergedByDay[weighIn.dayIdentifier] = weighIn
        }
        let merged = mergedByDay.values.sorted { $0.selectedSampleDate < $1.selectedSampleDate }
        return encodedArchive(merged, fallback: primaryData)
    }

    func decodedArchive<T: Decodable>(_ raw: String, as type: T.Type) -> T? {
        guard !raw.isEmpty, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func encodedArchive<T: Encodable>(_ value: T, fallback: String) -> String {
        StableJSON.string(value) ?? fallback
    }

    func mergedMealEntries(primary: [MealEntry], secondary: [MealEntry]) -> [MealEntry] {
        var seen = Set<UUID>()
        var merged: [MealEntry] = []

        for entry in (secondary + primary).sorted(by: { $0.createdAt > $1.createdAt }) {
            guard !seen.contains(entry.id) else { continue }
            seen.insert(entry.id)
            merged.append(entry)
        }

        return merged
    }

    func mergedExerciseEntriesForCloud(primary: [ExerciseEntry], secondary: [ExerciseEntry]) -> [ExerciseEntry] {
        var seenIDs = Set<UUID>()
        var mergedByKey: [String: ExerciseEntry] = [:]

        for entry in (secondary + primary) {
            let mergeKey = workoutMergeKey(for: entry)
            guard !seenIDs.contains(entry.id) else { continue }
            seenIDs.insert(entry.id)

            guard let existing = mergedByKey[mergeKey] else {
                mergedByKey[mergeKey] = entry
                continue
            }

            if entry.reclassifiedWalkingCalories > existing.reclassifiedWalkingCalories {
                mergedByKey[mergeKey] = entry
            }
        }

        // The id settles ties, so the same workouts always come out in the same order.
        return mergedByKey.values.sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
    }

    func bootstrapCloudSync(trigger: CloudSyncTrigger = .foreground) async {
        guard !cloudSyncStatus.isInFlight else { return }
        defer {
            hasBootstrappedCloudSync = true
            cloudSyncStatus.isInFlight = false
        }

        cloudSyncStatus.isInFlight = true
        setCloudSyncStatus(
            level: .checking,
            title: "Checking iCloud sync",
            detail: cloudSyncProgressDetail(for: trigger)
        )

        var subscriptionWarning: String?

        do {
            try await AppCloudSyncService.shared.ensureSubscription()
        } catch {
            subscriptionWarning = "Sync can still work, but CloudKit background pushes may be delayed on this device."
        }

        let localUpdatedAt = cloudSyncLocalModifiedAt
        let localDeviceType = currentCloudOriginDeviceType

        do {
            if let cloudEnvelope = try await AppCloudSyncService.shared.fetchEnvelope() {
                let localPayload = cloudSyncPayload
                let cloudIsNewer = cloudEnvelope.updatedAt > localUpdatedAt
                let primaryPayload = cloudIsNewer ? cloudEnvelope.payload : localPayload
                let secondaryPayload = cloudIsNewer ? localPayload : cloudEnvelope.payload
                let primaryDeviceType = cloudIsNewer ? cloudEnvelope.originDeviceType : localDeviceType
                let secondaryDeviceType = cloudIsNewer ? localDeviceType : cloudEnvelope.originDeviceType
                let localDeviceID = currentHealthSourceDeviceID
                let primaryDeviceID = cloudIsNewer ? cloudEnvelope.originDeviceID : localDeviceID
                let secondaryDeviceID = cloudIsNewer ? localDeviceID : cloudEnvelope.originDeviceID
                // Merging decodes the whole history, so skip it when there is nothing to merge.
                let mergedPayload = cloudEnvelope.payload == localPayload ? localPayload : mergedCloudSyncPayload(
                    primary: primaryPayload,
                    secondary: secondaryPayload,
                    primaryDeviceType: primaryDeviceType,
                    secondaryDeviceType: secondaryDeviceType,
                    primaryDeviceID: primaryDeviceID,
                    secondaryDeviceID: secondaryDeviceID
                )
                let mergedUpdatedAt = max(localUpdatedAt, cloudEnvelope.updatedAt)

                if mergedPayload != localPayload {
                    cloudSyncStatus.lastSyncedPayload = mergedPayload
                    await MainActor.run {
                        applyCloudSyncPayload(mergedPayload, updatedAt: mergedUpdatedAt)
                    }
                } else if mergedUpdatedAt > localUpdatedAt {
                    cloudSyncLocalModifiedAt = mergedUpdatedAt
                }

                // Which device uploaded last doesn't matter: uploading only to change that made two
                // devices answer each other's uploads forever.
                if cloudEnvelope.payload != mergedPayload
                    || cloudEnvelope.storageVersion < Self.cloudSyncStorageVersion {
                    let timestamp = max(localUpdatedAt, Date().timeIntervalSince1970)
                    cloudSyncLocalModifiedAt = timestamp
                    try await AppCloudSyncService.shared.saveEnvelope(
                        CloudSyncEnvelope(
                            updatedAt: timestamp,
                            payload: mergedPayload,
                            storageVersion: Self.cloudSyncStorageVersion,
                            originDeviceType: localDeviceType,
                            originDeviceID: currentHealthSourceDeviceID
                        )
                    )
                }
                cloudSyncStatus.lastSyncedPayload = mergedPayload
                setCloudSyncStatus(
                    level: .synced,
                    title: "iCloud sync is working",
                    detail: cloudSyncSuccessDetail(
                        for: trigger,
                        fallbackDetail: subscriptionWarning
                    ),
                    markSuccessAt: Date(timeIntervalSince1970: mergedUpdatedAt)
                )
            } else {
                ensureExplicitPrimaryHealthSourceForNewCloudAccount()
                let localPayload = cloudSyncPayload
                let timestamp = max(localUpdatedAt, Date().timeIntervalSince1970)
                cloudSyncLocalModifiedAt = timestamp
                try await AppCloudSyncService.shared.saveEnvelope(
                    CloudSyncEnvelope(
                        updatedAt: timestamp,
                        payload: localPayload,
                        storageVersion: Self.cloudSyncStorageVersion,
                        originDeviceType: localDeviceType,
                        originDeviceID: currentHealthSourceDeviceID
                    )
                )
                cloudSyncStatus.lastSyncedPayload = localPayload
                setCloudSyncStatus(
                    level: .synced,
                    title: "iCloud sync is working",
                    detail: cloudSyncSuccessDetail(
                        for: trigger,
                        fallbackDetail: subscriptionWarning
                    ),
                    markSuccessAt: Date(timeIntervalSince1970: timestamp)
                )
            }
        } catch {
            updateCloudSyncStatusAfterFailure(error)
        }
    }

    @MainActor
    func applyCloudSyncPayload(_ payload: CloudSyncPayload, updatedAt: Double) {
        isApplyingCloudSync = true

        // Going through setup again on one device neither opens it on the others nor gets cut short by them.
        if payload.hasCompletedOnboarding, !canopy.setup.isReplay { hasCompletedOnboarding = true }
        storedDeficitCalories = payload.deficitCalories
        useWeekendDeficit = payload.useWeekendDeficit
        storedWeekendDeficitCalories = payload.weekendDeficitCalories
        goalTypeRaw = payload.goalTypeRaw
        storedSurplusCalories = payload.surplusCalories
        if let fixedGoalCalories = payload.fixedGoalCalories {
            storedFixedGoalCalories = fixedGoalCalories
        }
        storedDailyGoalTypeArchiveData = payload.dailyGoalTypeArchiveData
        legacyStoredProteinGoal = payload.proteinGoal
        storedEntriesData = payload.mealEntriesData
        storedTrackedNutrientsData = payload.trackedNutrientsData
        storedNutrientGoalsData = payload.nutrientGoalsData
        lastCentralDayIdentifier = payload.lastCentralDayIdentifier
        selectedAppIconChoiceRaw = payload.selectedAppIconChoiceRaw
        storedDailyEntryArchiveData = payload.dailyEntryArchiveData
        storedDailyCalorieGoalArchiveData = payload.dailyCalorieGoalArchiveData
        storedDailyBurnedCalorieArchiveData = payload.dailyBurnedCalorieArchiveData
        storedDailyExerciseArchiveData = payload.dailyExerciseArchiveData
        storedVenueMenusData = payload.venueMenusData
        storedVenueMenuSignaturesData = payload.venueMenuSignaturesData
        storedQuickAddFoodsData = payload.quickAddFoodsData
        useAIBaseServings = payload.useAIBaseServings
        aiPortionMeasurementPreferenceRaw = payload.aiPortionMeasurementPreferenceRaw
            ?? AIPortionMeasurementPreference.preferWeight.rawValue
        storedCalibrationStateData = payload.calibrationStateData ?? ""
        storedCalorieBalanceStateData = payload.calorieBalanceStateData ?? ""
        storedHealthWeighInsData = payload.healthWeighInsData ?? ""
        storedSyncedHealthProfileData = payload.syncedHealthProfileData ?? ""
        storedSyncedTodayWorkoutsData = payload.syncedTodayWorkoutsData ?? ""
        storedSyncedHealthSourceDeviceTypeRaw = payload.syncedHealthSourceDeviceTypeRaw ?? ""
        storedSyncedHealthSourceDeviceID = payload.syncedHealthSourceDeviceID ?? ""
        storedPrimaryHealthSourceDeviceID = payload.primaryHealthSourceDeviceID ?? ""
        storedPrimaryHealthSourceDeviceTypeRaw = payload.primaryHealthSourceDeviceTypeRaw ?? ""
        caloriePlanningModeRaw = payload.caloriePlanningModeRaw ?? caloriePlanningModeRaw
        storedWeightGoalStateData = payload.weightGoalStateData ?? ""
        bmrSourceRaw = payload.bmrSourceRaw ?? bmrSourceRaw
        storedManualBMRCalories = payload.manualBMRCalories ?? storedManualBMRCalories
        storedManualProfileAge = payload.manualProfileAge ?? storedManualProfileAge
        storedManualProfileSexRaw = payload.manualProfileSexRaw ?? storedManualProfileSexRaw
        storedManualProfileHeightFeet = payload.manualProfileHeightFeet ?? storedManualProfileHeightFeet
        storedManualProfileHeightInches = payload.manualProfileHeightInches ?? storedManualProfileHeightInches
        storedManualProfileWeightPounds = payload.manualProfileWeightPounds ?? storedManualProfileWeightPounds
        cloudSyncLocalModifiedAt = updatedAt

        loadTrackingPreferences()
        // Settings first: loading the archives recalculates today's goal from them.
        loadCalorieBalanceState()
        loadCalibrationState()
        loadWeightGoalState()
        loadDailyEntryArchive()
        loadHealthWeighIns()
        loadQuickAddFoods()
        loadCloudSyncedHealthState()
        loadVenueMenus()
        selectedMenuType = menuService.currentMenuType()
        applyCentralTimeTransitions(forceMenuReload: false)
        syncInputFieldsToTrackedNutrients()
        AppIconManager.apply(selectedAppIconChoice, themeRaw: appThemeStyleRaw)
        syncCurrentDayGoalArchive()
        persistStateSnapshot()

        isApplyingCloudSync = false
    }

    func loadCloudSyncedHealthState() {
        if
            !storedSyncedHealthProfileData.isEmpty,
            let data = storedSyncedHealthProfileData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(HealthKitService.SyncedProfile.self, from: data)
        {
            cloudSyncedHealthProfile = decoded
        } else {
            cloudSyncedHealthProfile = nil
        }

        if
            !storedSyncedTodayWorkoutsData.isEmpty,
            let data = storedSyncedTodayWorkoutsData.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([ExerciseEntry].self, from: data)
        {
            cloudSyncedTodayWorkouts = decoded
        } else {
            cloudSyncedTodayWorkouts = []
        }
    }

    var selectedAppIconChoice: AppIconChoice {
        AppIconChoice(rawValue: selectedAppIconChoiceRaw) ?? .standard
    }

    var cloudSyncPayload: CloudSyncPayload {
        let liveProfileData: String? = {
            guard isCurrentDevicePrimaryHealthSource, let profile = healthKitService.profile else {
                return storedSyncedHealthProfileData.isEmpty ? nil : storedSyncedHealthProfileData
            }
            return StableJSON.string(profile)
        }()

        let liveWorkoutData: String? = {
            // Until Health has answered, an empty list means "unknown", not "no workouts".
            guard isCurrentDevicePrimaryHealthSource, healthKitService.hasFreshDataToday else {
                return storedSyncedTodayWorkoutsData.isEmpty ? nil : storedSyncedTodayWorkoutsData
            }
            return StableJSON.string(healthKitService.todayWorkouts)
        }()
        let effectivePrimaryHealthSourceDeviceID = primaryHealthSourceDeviceIDForSync
        let effectivePrimaryHealthSourceDeviceTypeRaw = primaryHealthSourceDeviceTypeForSync.rawValue

        return CloudSyncPayload(
            hasCompletedOnboarding: hasCompletedOnboarding || canopy.setup.isReplay,
            deficitCalories: storedDeficitCalories,
            useWeekendDeficit: useWeekendDeficit,
            weekendDeficitCalories: storedWeekendDeficitCalories,
            goalTypeRaw: goalTypeRaw,
            surplusCalories: storedSurplusCalories,
            fixedGoalCalories: storedFixedGoalCalories,
            dailyGoalTypeArchiveData: storedDailyGoalTypeArchiveData,
            proteinGoal: legacyStoredProteinGoal,
            mealEntriesData: storedEntriesData,
            trackedNutrientsData: storedTrackedNutrientsData,
            nutrientGoalsData: storedNutrientGoalsData,
            lastCentralDayIdentifier: lastCentralDayIdentifier,
            selectedAppIconChoiceRaw: selectedAppIconChoiceRaw,
            dailyEntryArchiveData: storedDailyEntryArchiveData,
            dailyCalorieGoalArchiveData: storedDailyCalorieGoalArchiveData,
            dailyBurnedCalorieArchiveData: storedDailyBurnedCalorieArchiveData,
            dailyExerciseArchiveData: storedDailyExerciseArchiveData,
            venueMenusData: storedVenueMenusData,
            venueMenuSignaturesData: storedVenueMenuSignaturesData,
            quickAddFoodsData: storedQuickAddFoodsData,
            useAIBaseServings: useAIBaseServings,
            aiPortionMeasurementPreferenceRaw: aiPortionMeasurementPreferenceRaw,
            calibrationStateData: storedCalibrationStateData,
            calorieBalanceStateData: storedCalorieBalanceStateData,
            healthWeighInsData: storedHealthWeighInsData,
            syncedHealthProfileData: liveProfileData,
            syncedTodayWorkoutsData: liveWorkoutData,
            syncedHealthSourceDeviceTypeRaw: isCurrentDevicePrimaryHealthSource
                ? currentCloudOriginDeviceType.rawValue
                : (storedSyncedHealthSourceDeviceTypeRaw.isEmpty ? nil : storedSyncedHealthSourceDeviceTypeRaw),
            syncedHealthSourceDeviceID: isCurrentDevicePrimaryHealthSource
                ? currentHealthSourceDeviceID
                : (storedSyncedHealthSourceDeviceID.isEmpty ? nil : storedSyncedHealthSourceDeviceID),
            primaryHealthSourceDeviceID: effectivePrimaryHealthSourceDeviceID.isEmpty
                ? nil
                : effectivePrimaryHealthSourceDeviceID,
            primaryHealthSourceDeviceTypeRaw: effectivePrimaryHealthSourceDeviceTypeRaw,
            caloriePlanningModeRaw: caloriePlanningModeRaw,
            weightGoalStateData: storedWeightGoalStateData,
            bmrSourceRaw: bmrSourceRaw,
            manualBMRCalories: storedManualBMRCalories,
            manualProfileAge: storedManualProfileAge,
            manualProfileSexRaw: storedManualProfileSexRaw,
            manualProfileHeightFeet: storedManualProfileHeightFeet,
            manualProfileHeightInches: storedManualProfileHeightInches,
            manualProfileWeightPounds: storedManualProfileWeightPounds
        )
    }

    var currentCloudOriginDeviceType: CloudSyncOriginDeviceType {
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

    var currentHealthSourceDeviceID: String {
        let resolved = AppDeviceIdentity.currentDeviceID()
        if localHealthSourceDeviceID != resolved {
            localHealthSourceDeviceID = resolved
        }
        return resolved
    }

    var primaryHealthSourceDeviceIDForSync: String {
        if storedPrimaryHealthSourceDeviceID.isEmpty, !storedSyncedHealthSourceDeviceID.isEmpty {
            return storedSyncedHealthSourceDeviceID
        }
        if storedPrimaryHealthSourceDeviceID.isEmpty, currentCloudOriginDeviceType == .iphone {
            return currentHealthSourceDeviceID
        }
        return storedPrimaryHealthSourceDeviceID
    }

    var primaryHealthSourceDeviceTypeForSync: CloudSyncOriginDeviceType {
        if let stored = CloudSyncOriginDeviceType(rawValue: storedPrimaryHealthSourceDeviceTypeRaw) {
            return stored
        }
        if
            storedPrimaryHealthSourceDeviceID.isEmpty,
            let synced = CloudSyncOriginDeviceType(rawValue: storedSyncedHealthSourceDeviceTypeRaw)
        {
            return synced
        }
        if storedPrimaryHealthSourceDeviceID.isEmpty, currentCloudOriginDeviceType == .iphone {
            return .iphone
        }
        return .unknown
    }

    var isCurrentDevicePrimaryHealthSource: Bool {
        let currentID = currentHealthSourceDeviceID
        if storedPrimaryHealthSourceDeviceID.isEmpty {
            if !storedSyncedHealthSourceDeviceID.isEmpty {
                return storedSyncedHealthSourceDeviceID == currentID
            }
            return currentCloudOriginDeviceType == .iphone
        }
        return storedPrimaryHealthSourceDeviceID == currentID
    }

    var primaryHealthSourceStatusText: String {
        if isCurrentDevicePrimaryHealthSource {
            return "This device is the primary Health source."
        }
        let sourceType = primaryHealthSourceDeviceTypeForSync
        switch sourceType {
        case .iphone:
            return "Another iPhone is the primary Health source."
        case .ipad:
            return "An iPad is the primary Health source."
        case .mac:
            return "A Mac is the primary Health source."
        case .unknown:
            return "Another device is the primary Health source."
        }
    }

    func makeThisDevicePrimaryHealthSource() {
        let deviceID = currentHealthSourceDeviceID
        storedPrimaryHealthSourceDeviceID = deviceID
        storedPrimaryHealthSourceDeviceTypeRaw = currentCloudOriginDeviceType.rawValue
        storedSyncedHealthSourceDeviceID = deviceID
        storedSyncedHealthSourceDeviceTypeRaw = currentCloudOriginDeviceType.rawValue

        if let profile = healthKitService.profile,
           let json = StableJSON.string(profile) {
            storedSyncedHealthProfileData = json
            cloudSyncedHealthProfile = profile
        }

        if let json = StableJSON.string(healthKitService.todayWorkouts) {
            storedSyncedTodayWorkoutsData = json
            cloudSyncedTodayWorkouts = healthKitService.todayWorkouts
        }

        syncCurrentDayGoalArchive()
        persistStateSnapshot()
        scheduleCloudSyncUpload(for: cloudSyncPayload)

        Task {
            await requestUnifiedHealthAccessAndRefresh()
            await MainActor.run {
                syncCurrentDayGoalArchive()
                scheduleCloudSyncUpload(for: cloudSyncPayload)
            }
        }
    }

    var cloudSyncStatusTint: Color {
        switch cloudSyncStatus.level {
        case .checking, .uploading:
            return AppTheme.info
        case .synced:
            return AppTheme.success
        case .warning:
            return AppTheme.warning
        case .error:
            return AppTheme.danger
        }
    }

    var cloudSyncLastSuccessText: String {
        guard let lastSuccessAt = cloudSyncStatus.lastSuccessAt else { return "No successful iCloud sync yet." }
        return "Last successful sync: \(lastSuccessAt.formatted(date: .abbreviated, time: .shortened))"
    }


}
