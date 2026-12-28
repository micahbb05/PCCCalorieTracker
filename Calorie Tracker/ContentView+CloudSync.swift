// Calorie Tracker 2026

import SwiftUI
import CloudKit
import UIKit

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
        scheduleCloudSyncUpload()
    }

    func scheduleCloudSyncUpload() {
        cloudSyncLocalModifiedAt = Date().timeIntervalSince1970
        cloudSyncUploadTask?.cancel()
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
            // Do not let a local edit race a pull or a primary-device switch.
            while cloudSyncStatus.isInFlight {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            cloudSyncStatus.isInFlight = true
            defer { cloudSyncStatus.isInFlight = false }
            // From here on the upload reads the live data, so a later change starts its own.
            cloudSyncUploadTask = nil
            do {
                try await AppCloudSyncService.shared.update(replacingUnreadable: true) { cloud in
                    combineWithCloud(cloud, isUploadingChange: true)
                }
                recordSeenCloudProgress()
                setCloudSyncStatus(
                    level: .synced,
                    title: "iCloud sync is working",
                    detail: "Your latest changes were uploaded to iCloud.",
                    markSuccessAt: Date()
                )
            } catch {
                cloudSyncStatus.lastSyncedPayload = nil
                updateCloudSyncStatusAfterFailure(error)
            }
        }
    }

    /// Only after iCloud has it, so a failed upload doesn't make a newer copy look old.
    private func recordSeenCloudProgress() {
        cloudProgressSeenAt = max(cloudProgressSeenAt, cloudSyncStatus.lastSyncedPayload?.progressUpdatedAt ?? 0)
    }

    /// Brings in what other devices saved and returns what iCloud should now hold, or nil when it already does.
    func combineWithCloud(_ cloud: CloudSyncEnvelope?, isUploadingChange: Bool) -> CloudSyncEnvelope? {
        let localUpdatedAt = cloudSyncLocalModifiedAt
        let localDeviceType = currentCloudOriginDeviceType
        let localDeviceID = currentHealthSourceDeviceID
        let now = max(localUpdatedAt, Date().timeIntervalSince1970)

        func envelope(_ payload: CloudSyncPayload) -> CloudSyncEnvelope {
            cloudSyncLocalModifiedAt = now
            cloudSyncStatus.lastSyncedPayload = payload
            return CloudSyncEnvelope(
                updatedAt: now,
                payload: payload,
                storageVersion: Self.cloudSyncStorageVersion,
                originDeviceType: localDeviceType,
                originDeviceID: localDeviceID
            )
        }

        guard let cloud else {
            ensureExplicitPrimaryHealthSourceForNewCloudAccount()
            var payload = cloudSyncPayload
            if isCurrentDevicePrimaryHealthSource, dailyCalorieGoalArchive[todayDayIdentifier] != nil {
                payload.progressUpdatedAt = now
                cloudProgressUpdatedAt = now
            }
            return envelope(payload)
        }

        let localPayload = cloudSyncPayload
        // The stored CloudKit owner wins even if a former primary has newer offline food edits.
        // An old copy decides nothing: not who is primary, and not the goals, calories burned or balance.
        let isOutdated = cloud.isOutdated(lastSeenProgressAt: cloudProgressSeenAt)
        let owner = isOutdated ? nil : cloud.primaryDevice
        let ownerID = owner?.id ?? localPayload.primaryHealthSourceDeviceID
        let ownerType = owner?.typeRaw ?? (ownerID == localDeviceID ? localDeviceType : .unknown).rawValue
        let isPublishingProgress = ownerID == localDeviceID && isCurrentDevicePrimaryHealthSource
        let keepsLocalProgress = isPublishingProgress || isOutdated
        var mergedPayload: CloudSyncPayload
        if cloud.payload == localPayload || (isUploadingChange && isPublishingProgress && cloud.payload == cloudSyncStatus.lastSyncedPayload) {
            // Merging decodes the whole history, so skip it when no other device has saved anything.
            mergedPayload = localPayload
        } else {
            // A change just made here is newer than anything saved before it, whatever the other clock says.
            let cloudIsNewer = !isUploadingChange && cloud.updatedAt > localUpdatedAt
            mergedPayload = mergedCloudSyncPayload(
                primary: cloudIsNewer ? cloud.payload : localPayload,
                secondary: cloudIsNewer ? localPayload : cloud.payload,
                progress: keepsLocalProgress ? localPayload : cloud.payload,
                // Days only one of them has are kept, whichever it is.
                previousProgress: keepsLocalProgress ? cloud.payload : localPayload,
                preferSecondaryFoodDays: preferredSecondaryFoodDays(
                    primaryDeviceID: cloudIsNewer ? cloud.originDeviceID : localDeviceID,
                    secondaryDeviceID: cloudIsNewer ? localDeviceID : cloud.originDeviceID,
                    ownerID: ownerID, otherDay: cloud.payload.lastCentralDayIdentifier
                )
            )
        }

        mergedPayload.primaryHealthSourceDeviceID = ownerID
        mergedPayload.primaryHealthSourceDeviceTypeRaw = ownerType
        let progressChanged = mergedPayload.dailyCalorieGoalArchiveData != cloud.payload.dailyCalorieGoalArchiveData
            || mergedPayload.dailyBurnedCalorieArchiveData != cloud.payload.dailyBurnedCalorieArchiveData
            || mergedPayload.dailyGoalTypeArchiveData != cloud.payload.dailyGoalTypeArchiveData
        if isPublishingProgress, progressChanged {
            mergedPayload.progressUpdatedAt = max(now, cloud.payload.progressUpdatedAt ?? 0)
        } else if mergedPayload.progressUpdatedAt == nil, cloud.storageVersion < Self.cloudSyncStorageVersion,
                  !mergedPayload.dailyCalorieGoalArchiveData.isEmpty {
            mergedPayload.progressUpdatedAt = cloud.updatedAt
        }

        let mergedUpdatedAt = max(localUpdatedAt, cloud.updatedAt)
        cloudSyncStatus.lastSyncedPayload = mergedPayload
        // A new publish time alone doesn't need everything loaded again.
        var datedLocalPayload = localPayload
        datedLocalPayload.progressUpdatedAt = mergedPayload.progressUpdatedAt
        if mergedPayload == datedLocalPayload {
            cloudProgressUpdatedAt = mergedPayload.progressUpdatedAt ?? 0
        }
        if mergedPayload != datedLocalPayload {
            applyCloudSyncPayload(mergedPayload, updatedAt: mergedUpdatedAt)
        } else if mergedUpdatedAt > localUpdatedAt {
            cloudSyncLocalModifiedAt = mergedUpdatedAt
        }

        // Which device uploaded last doesn't matter: uploading only to change that made two
        // devices answer each other's uploads forever.
        guard cloud.payload != mergedPayload || cloud.storageVersion < Self.cloudSyncStorageVersion else { return nil }
        return envelope(mergedPayload)
    }

    // MARK: - Recording changes

    /// Call after loading, so what was just read isn't recorded as a change made here.
    func resetSyncBaseline() {
        syncBaseline.entries = entries
        syncBaseline.savedFoods = quickAddFoods
        syncBaseline.recipes = recipes
    }

    /// Call after today's lists are archived: at midnight they empty because their items moved to the finished day.
    func recordEntryChanges() {
        let old = syncBaseline.entries
        syncBaseline.entries = entries
        recordSyncChanges(from: old, to: entries, isSame: ==) { id in
            dailyEntryArchive.values.contains { $0.contains { $0.id == id } }
        }
    }

    func recordSavedFoodChanges() {
        let old = syncBaseline.savedFoods
        syncBaseline.savedFoods = quickAddFoods
        // Logging a food isn't an edit, and must not beat one made on another device.
        recordSyncChanges(from: old, to: quickAddFoods, isSame: { $0.withLastUsedAt($1.lastUsedAt) == $1 })
    }

    func recordRecipeChanges() {
        let old = syncBaseline.recipes
        syncBaseline.recipes = recipes
        recordSyncChanges(from: old, to: recipes, isSame: { $0.withLastUsedAt($1.lastUsedAt) == $1 })
    }

    func recordSyncChanges<Item: Identifiable & Equatable>(
        from old: [Item],
        to new: [Item],
        isSame: (Item, Item) -> Bool,
        isMoved: (UUID) -> Bool = { _ in false }
    ) where Item.ID == UUID {
        guard old != new else { return }
        let marks = SyncMerge.marks(from: storedSyncMarksData)
        let updated = SyncMerge.marks(
            marks, recording: old, to: new, at: Date().timeIntervalSince1970, isMoved: isMoved, isSame: isSame
        )
        guard updated != marks, let json = StableJSON.string(updated) else { return }
        storedSyncMarksData = json
    }

    private func preferredSecondaryFoodDays(
        primaryDeviceID: String?, secondaryDeviceID: String?, ownerID: String?, otherDay: String
    ) -> Set<String> {
        guard let ownerID, secondaryDeviceID == ownerID, primaryDeviceID != ownerID else { return [] }
        return Set([todayDayIdentifier, lastCentralDayIdentifier, otherDay].filter { !$0.isEmpty })
    }

    func mergedCloudSyncPayload(
        primary: CloudSyncPayload,
        secondary: CloudSyncPayload,
        progress: CloudSyncPayload,
        previousProgress: CloudSyncPayload?,
        preferSecondaryFoodDays: Set<String> = []
    ) -> CloudSyncPayload {
        let primaryMarks = SyncMerge.marks(from: primary.syncMarksData)
        let secondaryMarks = SyncMerge.marks(from: secondary.syncMarksData)
        let mergedMarks = SyncMerge.merged(primaryMarks, secondaryMarks)
        let mergedEntryArchiveData = mergedMealEntryArchiveData(
            primaryData: primary.dailyEntryArchiveData,
            secondaryData: secondary.dailyEntryArchiveData,
            preferSecondaryDayIdentifiers: preferSecondaryFoodDays,
            primaryMarks: primaryMarks,
            secondaryMarks: secondaryMarks
        )
        let sharingAnswers = SharingAnswers.merged(primary.sharingAnswers ?? [:], secondary.sharingAnswers ?? [:])
        // Keep old days missing from the current primary, including records written by older versions.
        let goals = backfilledProgressArchive(
            progress.dailyCalorieGoalArchiveData, previousProgress?.dailyCalorieGoalArchiveData, values: Int.self
        )
        let burned = backfilledProgressArchive(
            progress.dailyBurnedCalorieArchiveData, previousProgress?.dailyBurnedCalorieArchiveData, values: Int.self
        )
        let goalTypes = backfilledProgressArchive(
            progress.dailyGoalTypeArchiveData, previousProgress?.dailyGoalTypeArchiveData, values: String.self
        )
        return CloudSyncPayload(
            hasCompletedOnboarding: primary.hasCompletedOnboarding || secondary.hasCompletedOnboarding,
            deficitCalories: progress.deficitCalories,
            useWeekendDeficit: progress.useWeekendDeficit,
            weekendDeficitCalories: progress.weekendDeficitCalories,
            goalTypeRaw: progress.goalTypeRaw,
            surplusCalories: progress.surplusCalories,
            fixedGoalCalories: progress.fixedGoalCalories,
            dailyGoalTypeArchiveData: goalTypes,
            proteinGoal: progress.proteinGoal,
            mealEntriesData: mergedTodayEntriesData(
                todayIdentifier: todayDayIdentifier,
                archiveData: mergedEntryArchiveData,
                fallback: preferredNonEmptyString(primary.mealEntriesData, fallback: secondary.mealEntriesData)
            ),
            trackedNutrientsData: preferredNonEmptyString(primary.trackedNutrientsData, fallback: secondary.trackedNutrientsData),
            nutrientGoalsData: progress.nutrientGoalsData,
            lastCentralDayIdentifier: max(primary.lastCentralDayIdentifier, secondary.lastCentralDayIdentifier),
            selectedAppIconChoiceRaw: primary.selectedAppIconChoiceRaw,
            dailyEntryArchiveData: mergedEntryArchiveData,
            dailyCalorieGoalArchiveData: goals,
            dailyBurnedCalorieArchiveData: burned,
            dailyExerciseArchiveData: "",
            venueMenusData: preferredNonEmptyString(primary.venueMenusData, fallback: secondary.venueMenusData),
            venueMenuSignaturesData: preferredNonEmptyString(primary.venueMenuSignaturesData, fallback: secondary.venueMenuSignaturesData),
            quickAddFoodsData: mergedListData(
                primary.quickAddFoodsData, secondary.quickAddFoodsData, primaryMarks: primaryMarks, secondaryMarks: secondaryMarks
            ) { (food: QuickAddFood, other: QuickAddFood) in food.withLastUsedAt(max(food.lastUsedAt, other.lastUsedAt)) } ?? "",
            useAIBaseServings: primary.useAIBaseServings,
            aiPortionMeasurementPreferenceRaw: primary.aiPortionMeasurementPreferenceRaw,
            calibrationStateData: progress.calibrationStateData,
            calorieBalanceStateData: progress.calorieBalanceStateData,
            healthWeighInsData: nil,
            syncedHealthProfileData: nil,
            syncedTodayWorkoutsData: nil,
            syncedHealthSourceDeviceTypeRaw: nil,
            syncedHealthSourceDeviceID: nil,
            primaryHealthSourceDeviceID: progress.primaryHealthSourceDeviceID,
            primaryHealthSourceDeviceTypeRaw: progress.primaryHealthSourceDeviceTypeRaw,
            caloriePlanningModeRaw: progress.caloriePlanningModeRaw,
            weightGoalStateData: nil,
            bmrSourceRaw: progress.bmrSourceRaw,
            manualBMRCalories: progress.manualBMRCalories,
            manualProfileAge: nil,
            manualProfileSexRaw: nil,
            manualProfileHeightFeet: nil,
            manualProfileHeightInches: nil,
            manualProfileWeightPounds: nil,
            recipesData: mergedListData(
                primary.recipesData, secondary.recipesData, primaryMarks: primaryMarks, secondaryMarks: secondaryMarks
            ) { (recipe: Recipe, other: Recipe) in recipe.withLastUsedAt(max(recipe.lastUsedAt, other.lastUsedAt)) },
            syncMarksData: mergedMarks.isEmpty ? nil : StableJSON.string(mergedMarks),
            adjustmentLedgerData: nil,
            nutrientGoalHistoryData: progress.nutrientGoalHistoryData,
            differentGoalDays: progress.differentGoalDays,
            saveUpPlanData: progress.saveUpPlanData,
            breakPlanData: progress.breakPlanData,
            healthWorkoutChangesData: nil,
            proteinPerPound: progress.proteinPerPound,
            look: .latest(primary.look, secondary.look),
            progressUpdatedAt: progress.progressUpdatedAt,
            weightPlanPreferences: progress.weightPlanPreferences,
            adjustmentMode: progress.adjustmentMode,
            burnAdjustment: progress.burnAdjustment,
            sharingAnswers: sharingAnswers.isEmpty ? nil : sharingAnswers
        )
    }

    /// Combines two saved lists. A list that is missing or can't be read, as from an older version, leaves the other as it is.
    func mergedListData<Item: Codable & Identifiable>(
        _ primaryData: String?,
        _ secondaryData: String?,
        primaryMarks: SyncMerge.Marks,
        secondaryMarks: SyncMerge.Marks,
        combine: (Item, Item) -> Item
    ) -> String? where Item.ID == UUID {
        guard let primaryData, let primary = decodedArchive(primaryData, as: [Item].self) else {
            return preferredNonEmptyString(secondaryData, fallback: primaryData)
        }
        let secondary = secondaryData.flatMap { decodedArchive($0, as: [Item].self) } ?? []
        let merged = SyncMerge.items(
            preferred: primary, other: secondary, preferredMarks: primaryMarks, otherMarks: secondaryMarks, combine: combine
        )
        return encodedArchive(merged, fallback: primaryData)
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

    func mergedMealEntryArchiveData(
        primaryData: String,
        secondaryData: String,
        preferSecondaryDayIdentifiers: Set<String>,
        primaryMarks: SyncMerge.Marks = [:],
        secondaryMarks: SyncMerge.Marks = [:]
    ) -> String {
        mergedDayArchiveData(
            primaryData, secondaryData, preferSecondaryDayIdentifiers: preferSecondaryDayIdentifiers,
            primaryMarks: primaryMarks, secondaryMarks: secondaryMarks
        ) { (_, entries: [MealEntry]) in entries.sorted { $0.createdAt > $1.createdAt } }
    }

    private func mergedDayArchiveData<Item: Codable & Identifiable>(
        _ primaryData: String,
        _ secondaryData: String,
        preferSecondaryDayIdentifiers: Set<String>,
        primaryMarks: SyncMerge.Marks,
        secondaryMarks: SyncMerge.Marks,
        arrange: (_ preferred: [Item], _ merged: [Item]) -> [Item]
    ) -> String where Item.ID == UUID {
        let key = Item.self == MealEntry.self ? DayArchive.foodKey : DayArchive.exerciseKey
        let primaryReading = DayArchive.read(primaryData, as: Item.self)
        let secondaryReading = DayArchive.read(secondaryData, as: Item.self)
        // The merged history replaces both copies, so the original of an unreadable one is kept.
        if primaryReading?.isDamaged != false { UnreadableData.keep(primaryData, key: key) }
        if secondaryReading?.isDamaged != false { UnreadableData.keep(secondaryData, key: key) }
        guard let primaryArchive = primaryReading?.days else {
            return secondaryReading == nil ? preferredNonEmptyString(primaryData, fallback: secondaryData) : secondaryData
        }
        guard let secondaryArchive = secondaryReading?.days else { return primaryData }

        var merged: [String: [Item]] = [:]
        for day in Set(primaryArchive.keys).union(secondaryArchive.keys) {
            let primary = primaryArchive[day] ?? []
            let secondary = secondaryArchive[day] ?? []
            let prefersSecondary = preferSecondaryDayIdentifiers.contains(day)
            let preferred = prefersSecondary ? secondary : primary
            merged[day] = arrange(preferred, SyncMerge.items(
                preferred: preferred,
                other: prefersSecondary ? primary : secondary,
                preferredMarks: prefersSecondary ? secondaryMarks : primaryMarks,
                otherMarks: prefersSecondary ? primaryMarks : secondaryMarks
            ))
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
        preferSecondaryDayIdentifiers: Set<String>,
        primaryMarks: SyncMerge.Marks = [:],
        secondaryMarks: SyncMerge.Marks = [:]
    ) -> String {
        mergedDayArchiveData(
            primaryData, secondaryData, preferSecondaryDayIdentifiers: preferSecondaryDayIdentifiers,
            primaryMarks: primaryMarks, secondaryMarks: secondaryMarks
        ) { (preferred: [ExerciseEntry], merged: [ExerciseEntry]) in
            // Both devices can hold the same workout under different ids; the preferred copy is kept.
            let ids = Set(preferred.map(\.id))
            return mergedExerciseEntriesForCloud(primary: merged, secondary: merged.filter { ids.contains($0.id) })
        }
    }

    private func backfilledProgressArchive<Value: Codable>(
        _ current: String, _ older: String?, values: Value.Type
    ) -> String {
        guard let older, let saved = decodedArchive(older, as: [String: Value].self) else { return current }
        guard let latest = decodedArchive(current, as: [String: Value].self) else { return older }
        return encodedArchive(saved.merging(latest) { _, current in current }, fallback: current)
    }

    func decodedArchive<T: Decodable>(_ raw: String, as type: T.Type) -> T? {
        guard !raw.isEmpty, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func encodedArchive<T: Encodable>(_ value: T, fallback: String) -> String {
        StableJSON.string(value) ?? fallback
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

    @discardableResult
    func bootstrapCloudSync(trigger: CloudSyncTrigger = .foreground) async -> UIBackgroundFetchResult {
        // Pushes are invalidations, not individual changes. A push received while
        // a save/pull is running must still fetch the newest head afterwards.
        if trigger == .push {
            while cloudSyncStatus.isInFlight || cloudSyncUploadTask != nil {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return .noData }
            }
        } else {
            guard !cloudSyncStatus.isInFlight, cloudSyncUploadTask == nil else { return .noData }
        }
        guard !Task.isCancelled else { return .noData }
        defer {
            hasBootstrappedCloudSync = true
            cloudSyncStatus.isInFlight = false
        }

        cloudSyncStatus.isInFlight = true
        // From before this was kept. Set first, so a build that finds another iCloud copy already knows better.
        if UserDefaults.standard.object(forKey: "cloudProgressSeenAt") == nil { cloudProgressSeenAt = cloudProgressUpdatedAt }
        // Answers from before their times were kept.
        SharingAnswers.record(givenAt: 0)
        setCloudSyncStatus(
            level: .checking,
            title: "Checking iCloud sync",
            detail: cloudSyncProgressDetail(for: trigger)
        )

        let before = cloudSyncPayload
        var subscriptionWarning: String?

        do {
            try await AppCloudSyncService.shared.ensureSubscription()
        } catch {
            subscriptionWarning = "Sync can still work, but CloudKit background pushes may be delayed on this device."
        }

        do {
            try await AppCloudSyncService.shared.update { cloud in
                combineWithCloud(cloud, isUploadingChange: false)
            }
            recordSeenCloudProgress()
            setCloudSyncStatus(
                level: .synced,
                title: "iCloud sync is working",
                detail: cloudSyncSuccessDetail(for: trigger, fallbackDetail: subscriptionWarning),
                markSuccessAt: Date()
            )
            return before == cloudSyncPayload ? .noData : .newData
        } catch {
            cloudSyncStatus.lastSyncedPayload = nil
            updateCloudSyncStatusAfterFailure(error)
            return .failed
        }
    }

    @MainActor
    func applyCloudSyncPayload(_ payload: CloudSyncPayload, updatedAt: Double) {
        isApplyingCloudSync = true
        let balanceBefore = calorieBalanceState
        let lastDayBefore = lastCentralDayIdentifier
        let lastBalancedDay = balanceBefore.lastObservedDayIdentifier
        let previousIntake = lastBalancedDay.map { dailyCalories(for: $0) }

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
        selectedAppIconChoiceRaw = payload.selectedAppIconChoiceRaw
        storedDailyEntryArchiveData = payload.dailyEntryArchiveData
        storedDailyCalorieGoalArchiveData = payload.dailyCalorieGoalArchiveData
        storedDailyBurnedCalorieArchiveData = payload.dailyBurnedCalorieArchiveData
        storedVenueMenusData = payload.venueMenusData
        storedVenueMenuSignaturesData = payload.venueMenuSignaturesData
        storedQuickAddFoodsData = payload.quickAddFoodsData
        storedCalibrationStateData = payload.calibrationStateData ?? storedCalibrationStateData
        storedCalorieBalanceStateData = payload.calorieBalanceStateData ?? storedCalorieBalanceStateData
        bmrSourceRaw = payload.bmrSourceRaw ?? bmrSourceRaw
        storedManualBMRCalories = payload.manualBMRCalories ?? storedManualBMRCalories
        proteinPerPound = payload.proteinPerPound ?? proteinPerPound
        useAIBaseServings = payload.useAIBaseServings
        aiPortionMeasurementPreferenceRaw = payload.aiPortionMeasurementPreferenceRaw
            ?? AIPortionMeasurementPreference.preferWeight.rawValue
        storedPrimaryHealthSourceDeviceID = payload.primaryHealthSourceDeviceID ?? ""
        storedPrimaryHealthSourceDeviceTypeRaw = payload.primaryHealthSourceDeviceTypeRaw ?? ""
        // A secondary can enter the new day first. Only this device closes out its own calorie balance.
        if !isCurrentDevicePrimaryHealthSource || lastDayBefore.isEmpty {
            lastCentralDayIdentifier = payload.lastCentralDayIdentifier
        }
        caloriePlanningModeRaw = payload.caloriePlanningModeRaw ?? caloriePlanningModeRaw
        storedSyncedWeightPlanPreferences = payload.weightPlanPreferences.flatMap { StableJSON.string($0) } ?? ""
        storedSyncedAdjustmentMode = payload.adjustmentMode ?? ""
        storedSyncedBurnAdjustmentData = payload.burnAdjustment.flatMap { StableJSON.string($0) } ?? ""
        if let answers = payload.sharingAnswers {
            SharingAnswers.apply(answers)
        }
        storedRecipesData = payload.recipesData ?? storedRecipesData
        storedSyncMarksData = payload.syncMarksData ?? ""
        // An older version of the app on another device doesn't send this.
        storedNutrientGoalHistoryData = NutrientGoalHistory.combinedData(
            payload.nutrientGoalHistoryData, storedNutrientGoalHistoryData
        ) ?? ""
        differentGoalDays = payload.differentGoalDays ?? differentGoalDays
        storedSaveUpPlanData = payload.saveUpPlanData ?? storedSaveUpPlanData
        storedBreakPlanData = payload.breakPlanData ?? storedBreakPlanData
        if let look = payload.look, CanopyThemeStore.shared.adopt(look) { CanopyThemeStore.shared.shareSoon() }
        cloudProgressUpdatedAt = payload.progressUpdatedAt ?? 0
        cloudSyncLocalModifiedAt = updatedAt

        reloadStoredState(balanceBefore: balanceBefore, lastDayBefore: lastDayBefore)
        if let lastBalancedDay, previousIntake != dailyCalories(for: lastBalancedDay) {
            recountCalorieBalance(afterChanging: lastBalancedDay)
        }

        isApplyingCloudSync = false
    }

    /// Loads everything again after sync or a restore has changed what is stored.
    func reloadStoredState(balanceBefore: CalorieBalanceState?, lastDayBefore: String) {
        loadTrackingPreferences()
        // Settings first: loading the archives recalculates today's goal from them.
        loadCalorieBalanceState()
        loadCalibrationState()
        loadWeightGoalState()
        loadDailyEntryArchive()
        if isCurrentDevicePrimaryHealthSource {
            restoreAdjustmentMode(balanceBefore: balanceBefore ?? calorieBalanceState, before: lastDayBefore)
        }
        loadHealthWeighIns()
        loadQuickAddFoods()
        loadRecipes()
        loadVenueMenus()
        selectedMenuType = menuService.currentMenuType()
        applyCentralTimeTransitions(forceMenuReload: false)
        syncInputFieldsToTrackedNutrients()
        AppIconManager.apply(selectedAppIconChoice, themeRaw: appThemeStyleRaw)
        syncCurrentDayGoalArchive()
        persistStateSnapshot()
        resetSyncBaseline()
    }

    var selectedAppIconChoice: AppIconChoice {
        AppIconChoice(rawValue: selectedAppIconChoiceRaw) ?? .standard
    }

    var cloudSyncPayload: CloudSyncPayload {
        let sharingAnswers = SharingAnswers.decoded(storedSharingAnswersData)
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
            dailyExerciseArchiveData: "",
            venueMenusData: storedVenueMenusData,
            venueMenuSignaturesData: storedVenueMenuSignaturesData,
            quickAddFoodsData: storedQuickAddFoodsData,
            useAIBaseServings: useAIBaseServings,
            aiPortionMeasurementPreferenceRaw: aiPortionMeasurementPreferenceRaw,
            calibrationStateData: storedCalibrationStateData,
            calorieBalanceStateData: storedCalorieBalanceStateData,
            healthWeighInsData: nil,
            syncedHealthProfileData: nil,
            syncedTodayWorkoutsData: nil,
            syncedHealthSourceDeviceTypeRaw: nil,
            syncedHealthSourceDeviceID: nil,
            primaryHealthSourceDeviceID: primaryHealthSourceDeviceIDForSync.isEmpty ? nil : primaryHealthSourceDeviceIDForSync,
            primaryHealthSourceDeviceTypeRaw: primaryHealthSourceDeviceTypeForSync.rawValue,
            caloriePlanningModeRaw: caloriePlanningModeRaw,
            weightGoalStateData: nil,
            bmrSourceRaw: bmrSourceRaw,
            manualBMRCalories: storedManualBMRCalories,
            manualProfileAge: nil,
            manualProfileSexRaw: nil,
            manualProfileHeightFeet: nil,
            manualProfileHeightInches: nil,
            manualProfileWeightPounds: nil,
            recipesData: storedRecipesData.isEmpty ? nil : storedRecipesData,
            syncMarksData: storedSyncMarksData.isEmpty ? nil : storedSyncMarksData,
            adjustmentLedgerData: nil,
            nutrientGoalHistoryData: storedNutrientGoalHistoryData.isEmpty ? nil : storedNutrientGoalHistoryData,
            differentGoalDays: differentGoalDays,
            saveUpPlanData: storedSaveUpPlanData,
            breakPlanData: storedBreakPlanData,
            healthWorkoutChangesData: nil,
            proteinPerPound: proteinPerPound,
            look: CanopyThemeStore.shared.synced,
            progressUpdatedAt: cloudProgressUpdatedAt > 0 ? cloudProgressUpdatedAt : nil,
            weightPlanPreferences: isCurrentDevicePrimaryHealthSource
                ? SyncedWeightPlanPreferences(weightGoalState)
                : decodedArchive(storedSyncedWeightPlanPreferences, as: SyncedWeightPlanPreferences.self),
            adjustmentMode: isCurrentDevicePrimaryHealthSource
                ? adjustmentLedger.mode.rawValue
                : (storedSyncedAdjustmentMode.isEmpty ? nil : storedSyncedAdjustmentMode),
            burnAdjustment: isCurrentDevicePrimaryHealthSource
                ? burnAdjustment
                : decodedArchive(storedSyncedBurnAdjustmentData, as: BurnAdjustment.self),
            sharingAnswers: sharingAnswers.isEmpty ? nil : sharingAnswers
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
        return storedPrimaryHealthSourceDeviceID.isEmpty ? currentHealthSourceDeviceID : storedPrimaryHealthSourceDeviceID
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
        return isCurrentDevicePrimaryHealthSource ? currentCloudOriginDeviceType : .unknown
    }

    var isCurrentDevicePrimaryHealthSource: Bool {
        AppDeviceIdentity.isPrimary(
            currentHealthSourceDeviceID,
            primaryID: storedPrimaryHealthSourceDeviceID,
            legacyPrimaryID: storedSyncedHealthSourceDeviceID
        )
    }

    var primaryHealthSourceStatusText: String {
        if isCurrentDevicePrimaryHealthSource {
            return "This is your primary device."
        }
        let sourceType = primaryHealthSourceDeviceTypeForSync
        switch sourceType {
        case .iphone:
            return "An iPhone is your primary device."
        case .ipad:
            return "An iPad is your primary device."
        case .mac:
            return "A Mac is your primary device."
        case .unknown:
            return "Another device is your primary device."
        }
    }

    func makeThisDevicePrimaryHealthSource() {
        guard !cloudSyncStatus.isInFlight, cloudSyncUploadTask == nil else { return }
        cloudSyncStatus.isInFlight = true
        cloudSyncStatus.isSwitchingPrimary = true
        cloudSyncStatus.primarySwitchFailure = nil
        if !AppUI.isCanopy {
            setCloudSyncStatus(level: .checking, title: "Switching primary device", detail: "Checking Apple Health and iCloud.")
        }
        Task {
            defer {
                cloudSyncStatus.isSwitchingPrimary = false
                cloudSyncStatus.isInFlight = false
            }
            await healthKitService.requestAccessAndRefresh()
            guard healthKitService.authorizationState == .connected else {
                reportPrimarySwitchFailure(level: .warning, title: "Apple Health access is needed",
                                           detail: "Allow Apple Health access on this device and try again.")
                return
            }
            let deviceID = currentHealthSourceDeviceID
            let deviceType = currentCloudOriginDeviceType
            var saved: CloudSyncEnvelope?
            do {
                try await AppCloudSyncService.shared.update { cloud in
                    var payload = combineWithCloud(cloud, isUploadingChange: false)?.payload
                        ?? cloud?.payload ?? cloudSyncPayload
                    payload.primaryHealthSourceDeviceID = deviceID
                    payload.primaryHealthSourceDeviceTypeRaw = deviceType.rawValue
                    let envelope = CloudSyncEnvelope(
                        updatedAt: max(Date().timeIntervalSince1970, cloud?.updatedAt ?? 0),
                        payload: payload, storageVersion: Self.cloudSyncStorageVersion,
                        originDeviceType: deviceType, originDeviceID: deviceID
                    )
                    saved = envelope
                    return envelope
                }
                if let saved {
                    if let preferences = saved.payload.weightPlanPreferences {
                        // The new primary starts from the last published estimate and reads its own weight history.
                        preferences.apply(to: &weightGoalState)
                        let burned = decodedArchive(saved.payload.dailyBurnedCalorieArchiveData, as: [String: Int].self)
                        weightGoalState.estimatedTDEECalories = burned?[todayDayIdentifier].map(Double.init)
                        saveWeightGoalState()
                    }
                    applyCloudSyncPayload(saved.payload, updatedAt: saved.updatedAt)
                    cloudSyncStatus.lastSyncedPayload = saved.payload
                    recordSeenCloudProgress()
                    stepActivityService.refreshIfAuthorized()
                    scheduleAdaptiveWeightGoalEvaluation(force: true)
                    syncCurrentDayGoalArchive()
                    handleCloudSyncPayloadChange(oldPayload: saved.payload, newPayload: cloudSyncPayload)
                }
                setCloudSyncStatus(level: .synced, title: "This device is primary",
                                   detail: "This device now updates your calorie goals and progress.",
                                   markSuccessAt: Date())
            } catch {
                let (level, title, detail) = cloudSyncStatusPresentation(for: error)
                reportPrimarySwitchFailure(level: level, title: title, detail: detail)
            }
        }
    }

    private func reportPrimarySwitchFailure(level: CloudSyncStatusLevel, title: String, detail: String) {
        if AppUI.isCanopy {
            cloudSyncStatus.primarySwitchFailure = (title, detail)
        } else {
            setCloudSyncStatus(level: level, title: title, detail: detail)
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
