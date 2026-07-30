// Calorie Tracker 2026

import Foundation

@MainActor
extension ContentView {
    var chatGPTMirrorIdentity: ChatGPTMirrorIdentity {
        let identity = ChatGPTMirrorIdentity.loadOrCreate(
            userId: chatGPTMirrorUserId,
            secret: chatGPTMirrorDeviceSecret
        )
        if chatGPTMirrorUserId != identity.mirrorUserId {
            chatGPTMirrorUserId = identity.mirrorUserId
        }
        if chatGPTMirrorDeviceSecret != identity.mirrorDeviceSecret {
            chatGPTMirrorDeviceSecret = identity.mirrorDeviceSecret
        }
        return identity
    }

    var chatGPTMirrorLastSyncText: String {
        guard chatGPTMirrorLastSyncAt > 0 else { return "Not synced yet" }
        return Date(timeIntervalSince1970: chatGPTMirrorLastSyncAt)
            .formatted(date: .abbreviated, time: .shortened)
    }

    func syncChatGPTMirror(trigger: String = "manual") async {
        guard !isPCCMenuUITestMode else { return }
        guard !isChatGPTMirrorSyncInFlight else { return }
        isChatGPTMirrorSyncInFlight = true
        chatGPTMirrorErrorMessage = nil
        chatGPTMirrorStatusMessage = "Syncing ChatGPT mirror"
        defer { isChatGPTMirrorSyncInFlight = false }

        do {
            let identity = chatGPTMirrorIdentity
            let service = ChatGPTMirrorService()
            try await service.syncSnapshot(makeChatGPTMirrorSnapshot(), identity: identity)
            let imports = try await service.pendingImports(identity: identity)
            let importedIDs = applyChatGPTPendingImports(imports)
            if !importedIDs.isEmpty {
                try await service.ackImports(ids: importedIDs, identity: identity)
            }
            chatGPTMirrorLastSyncAt = Date().timeIntervalSince1970
            chatGPTMirrorStatusMessage = chatGPTMirrorConnectionRevoked ? "Access revoked" : "Ready for ChatGPT"
            persistStateSnapshot()
            scheduleCloudSyncUpload(for: cloudSyncPayload)
        } catch {
            chatGPTMirrorErrorMessage = error.localizedDescription
            chatGPTMirrorStatusMessage = "ChatGPT sync failed"
        }
    }

    func createChatGPTPairingCode() async {
        guard !isChatGPTMirrorSyncInFlight else { return }
        isChatGPTMirrorSyncInFlight = true
        chatGPTMirrorErrorMessage = nil
        chatGPTMirrorStatusMessage = "Creating pairing code"
        defer { isChatGPTMirrorSyncInFlight = false }

        do {
            let identity = chatGPTMirrorIdentity
            let service = ChatGPTMirrorService()
            try await service.syncSnapshot(makeChatGPTMirrorSnapshot(), identity: identity)
            chatGPTPairingCode = try await service.createPairingCode(identity: identity)
            chatGPTMirrorConnectionRevoked = false
            chatGPTMirrorLastSyncAt = Date().timeIntervalSince1970
            chatGPTMirrorStatusMessage = "Pairing code ready"
            persistStateSnapshot()
            scheduleCloudSyncUpload(for: cloudSyncPayload)
        } catch {
            chatGPTMirrorErrorMessage = error.localizedDescription
            chatGPTMirrorStatusMessage = "Could not create code"
        }
    }

    func revokeChatGPTMirror() async {
        guard !isChatGPTMirrorSyncInFlight else { return }
        isChatGPTMirrorSyncInFlight = true
        chatGPTMirrorErrorMessage = nil
        defer { isChatGPTMirrorSyncInFlight = false }

        do {
            try await ChatGPTMirrorService().revokeChatGPT(identity: chatGPTMirrorIdentity)
            chatGPTPairingCode = nil
            chatGPTMirrorConnectionRevoked = true
            chatGPTMirrorStatusMessage = "Access revoked"
            persistStateSnapshot()
            scheduleCloudSyncUpload(for: cloudSyncPayload)
        } catch {
            chatGPTMirrorErrorMessage = error.localizedDescription
            chatGPTMirrorStatusMessage = "Revoke failed"
        }
    }

    func makeChatGPTMirrorSnapshot() -> ChatGPTMirrorSyncSnapshot {
        let context = makeCalorieChatContext()
        return ChatGPTMirrorSyncSnapshot(
            generatedAt: Date(),
            goals: context?.goals,
            mealEntries: allMirrorMealEntries(),
            quickAddFoods: quickAddFoods,
            recipes: recipes,
            weightLogs: context?.weightLogs ?? []
        )
    }

    private func allMirrorMealEntries() -> [MealEntry] {
        var byID: [UUID: MealEntry] = [:]
        for entry in dailyEntryArchive.values.flatMap({ $0 }) {
            byID[entry.id] = entry
        }
        for entry in entries {
            byID[entry.id] = entry
        }
        return byID.values.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    private func applyChatGPTPendingImports(_ imports: [ChatGPTPendingImport]) -> [String] {
        var acked: [String] = []
        var didChangeEntries = false
        var didChangeQuickAdds = false
        var didChangeRecipes = false

        for pending in imports {
            switch pending.type {
            case .mealEntry:
                guard let entry = pending.mealEntry else { continue }
                let dayIdentifier = centralDayIdentifier(for: entry.createdAt)
                var dayEntries = entries(forDayIdentifier: dayIdentifier)
                guard !dayEntries.contains(where: { $0.id == entry.id }) else {
                    acked.append(pending.id)
                    continue
                }
                dayEntries.append(entry)
                dayEntries = normalizedEntries(dayEntries)
                if dayIdentifier == todayDayIdentifier {
                    entries = dayEntries
                    saveEntries()
                }
                dailyEntryArchive[dayIdentifier] = dayEntries
                didChangeEntries = true
                acked.append(pending.id)

            case .quickAddFood:
                guard let food = pending.quickAddFood else { continue }
                if let index = quickAddFoods.firstIndex(where: { $0.id == food.id }) {
                    quickAddFoods[index] = food
                } else if !quickAddFoods.contains(where: { MealEntry.normalizedName($0.name).caseInsensitiveCompare(MealEntry.normalizedName(food.name)) == .orderedSame }) {
                    quickAddFoods.append(food)
                }
                didChangeQuickAdds = true
                acked.append(pending.id)

            case .recipe:
                guard let recipe = pending.recipe else { continue }
                if let index = recipes.firstIndex(where: { $0.id == recipe.id }) {
                    recipes[index] = recipe
                } else if !recipes.contains(where: { $0.name.caseInsensitiveCompare(recipe.name) == .orderedSame }) {
                    recipes.append(recipe)
                }
                didChangeRecipes = true
                acked.append(pending.id)
            }
        }

        if didChangeEntries {
            saveDailyEntryArchive()
            syncCurrentDayGoalArchive()
            syncWidgetSnapshot(force: true)
            pushWatchSnapshot()
        }
        if didChangeQuickAdds {
            saveQuickAddFoods()
        }
        if didChangeRecipes {
            saveRecipes()
        }
        return acked
    }
}
