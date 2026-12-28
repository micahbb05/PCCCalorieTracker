// Calorie Tracker 2026

import SwiftUI
import UIKit

extension ContentView {

    func handleOnAppear() {
        if isPCCMenuUITestMode {
            return
        }

        LogBackup.saveFirstCopy()
        // Everything is read from storage below, including anything Siri added.
        _ = ShortcutLogSignal.consume()
        bootstrapPersistentStateStore()
        // Before sync, which can finish setup on a device that is new to the app.
        canopy.isShowingWhatsNew = CanopyWhatsNew.isDue()
        if AppUI.isCanopy, !canopy.isShowingWhatsNew { CanopyWhatsNew.markSeen() }
        sanitizeStoredGoals()
        loadTrackingPreferences()
        loadCalibrationState()
        loadWeightGoalState()
        loadCalorieBalanceState()
        loadDailyEntryArchive()
        loadHealthWeighIns()
        loadQuickAddFoods()
        loadRecipes()
        loadVenueMenus()
        selectedMenuType = menuService.currentMenuType()
        Task(priority: .userInitiated) {
            await preloadMenuForNutrientDiscovery()
        }
        Task(priority: .utility) {
            await bootstrapCloudSync(trigger: .launch)
        }
        applyCentralTimeTransitions(forceMenuReload: false)
        if adjustmentLedger.estimate?.day != todayDayIdentifier { refreshLearnedBurn() }
        moveToLearnedIfNeeded()
        correctCompletedDayIfNeeded()
        resetSyncBaseline()
        syncInputFieldsToTrackedNutrients()
        // Pink could be picked before the icon followed the theme, and older widgets still color themselves by it.
        if AppUI.isCanopy, selectedAppIconChoice != .standard { selectedAppIconChoiceRaw = AppIconChoice.standard.rawValue }
        AppIconManager.apply(selectedAppIconChoice, themeRaw: appThemeStyleRaw)
        stepActivityService.refreshIfAuthorized()
        startLiveInputTimeout()
        Task {
            await healthKitService.refreshIfPossible()
            await MainActor.run {
                scheduleCalibrationEvaluation()
                scheduleAdaptiveWeightGoalEvaluation()
            }
        }
        syncCurrentDayGoalArchive()
        scheduleCalibrationEvaluation()
        scheduleAdaptiveWeightGoalEvaluation()
        persistStateSnapshot()
        bootstrapSmartMealReminders()
        if UIApplication.shared.applicationState != .background { takeInWatchLogs() }
        pushWatchSnapshot()
        if WatchFoodStore().menuText == nil {
            Task {
                try? await Task.sleep(for: .seconds(3))
                if WatchAppSyncService.shared.hasWatchApp { updateWatchFoods() }
            }
        }
        if AddOptionsShortcutRouter.consumePendingOpenAddOptions() {
            handleOpenAddOptionsShortcutRequest()
        }
        consumePendingShortcutDestination()
        openPendingShortcutText()
    }

    func pushWatchSnapshot() {
        WatchAppSyncService.shared.push(context: makeWatchSnapshotContext())
    }

    func makeWatchSnapshotContext() -> [String: Any] {
        let mealType = menuService.currentMenuType()
        let mealTitle = mealType.title

        var venueMenuItems: [String: [String]] = [:]
        for venue in DiningVenue.allCases {
            let items = menu(for: venue, menuType: mealType)
                .lines
                .flatMap(\.items)
                .map(\.name)
                .prefix(20)
                .map { $0 }
            venueMenuItems[venue.rawValue] = items
        }


        let activityCalories = max(effectiveActivityCaloriesToday + exerciseCaloriesToday, 0)

        let context: [String: Any] = [
            "goalCalories": calorieGoal,
            "activityCalories": activityCalories,
            "burnedCalories": burnedCaloriesToday,
            "currentMealTitle": mealTitle,
            "goalTypeRaw": goalTypeForDay(todayDayIdentifier).rawValue,
            "selectedAppIconChoiceRaw": selectedAppIconChoiceRaw,
            "venueMenuItems": venueMenuItems,
            "entries": WatchAppSyncService.entriesPayload(for: entries)
        ]
        return context.merging(WatchFoodStore().payload(includingWaiting: false)) { context, _ in context }
    }

    var isPCCMenuUITestMode: Bool {
        UserDefaults.standard.bool(forKey: Self.pccMenuUITestLaunchArgument)
            || ProcessInfo.processInfo.arguments.contains("-\(Self.pccMenuUITestLaunchArgument)")
            || ProcessInfo.processInfo.arguments.contains(Self.pccMenuUITestLaunchArgument)
            || ProcessInfo.processInfo.environment[Self.pccMenuUITestLaunchArgument] == "1"
    }

    var uiTestPCCMenuRoot: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [backgroundTop, backgroundBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            MenuSheetView(
                menu: Self.pccMenuUITestFixture,
                venue: .fourWinds,
                sourceTitle: DiningVenue.fourWinds.title,
                mealTitle: "Dinner",
                selectedMenuType: .dinner,
                availableMenuTypes: [.lunch, .dinner],
                trackedNutrientKeys: trackedNutrientKeys,
                selectedItemQuantities: Binding(
                    get: {
                        selectedMenuItemQuantitiesByVenue[.fourWinds]?[.dinner]
                            ?? ["entree-1": 1]
                    },
                    set: { newValue in
                        var venueCache = selectedMenuItemQuantitiesByVenue[.fourWinds] ?? [:]
                        venueCache[.dinner] = newValue
                        selectedMenuItemQuantitiesByVenue[.fourWinds] = venueCache
                    }
                ),
                selectedItemMultipliers: Binding(
                    get: {
                        selectedMenuItemMultipliersByVenue[.fourWinds]?[.dinner]
                            ?? ["entree-1": 1.0]
                    },
                    set: { newValue in
                        var venueCache = selectedMenuItemMultipliersByVenue[.fourWinds] ?? [:]
                        venueCache[.dinner] = newValue
                        selectedMenuItemMultipliersByVenue[.fourWinds] = venueCache
                    }
                ),
                isLoading: false,
                errorMessage: nil,
                onRetry: {},
                onAddSelected: {},
                onPhotoPlate: nil,
                onVenueChange: { _ in },
                onMenuTypeChange: { _ in },
                onClose: nil,
                bottomOverlayClearance: 0,
                onRequestExternalAIPopup: {
                    isEmbeddedMenuAIPopupPresented = true
                },
                requestedExternalAIPickerSource: embeddedMenuRequestedAIPickerSource,
                clearRequestedExternalAIPickerSource: {
                    embeddedMenuRequestedAIPickerSource = nil
                },
                onAddToQuickAdd: { food in
                    addMenuItemToQuickAdd(food)
                },
                quickAddFoodNames: Set(quickAddFoods.map(\.name))
            )
            .safeAreaInset(edge: .bottom) {
                Color.clear
                    .frame(height: Self.embeddedMenuBottomClearance)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            topSafeAreaShield
            bottomTabBar
        }
        .onAppear {
            selectedTab = .add
        }
    }

    static var pccMenuUITestFixture: NutrisliceMenu {
        let entreeItems = (1...12).map { index in
            MenuItem(
                id: "entree-\(index)",
                name: index == 1 ? "Grilled Chicken Bowl" : "Entree Item \(index)",
                calories: 300 + index * 15,
                nutrientValues: [
                    "calories": 300 + index * 15,
                    "g_protein": 18 + index,
                    "g_carbs": 20 + index * 2,
                    "g_fat": 8 + index
                ],
                servingAmount: 6,
                servingUnit: "oz"
            )
        }

        let lineNames = [
            "Entrees",
            "Sides",
            "Vegetables",
            "Soups",
            "Salads",
            "Sandwiches",
            "Pizza",
            "Pasta",
            "Grill",
            "Rice Bowls",
            "Bakery",
            "Desserts"
        ]

        let lines = lineNames.enumerated().map { offset, lineName in
            let itemCount = lineName == "Entrees" ? entreeItems.count : 3
            let items = lineName == "Entrees"
                ? entreeItems
                : (1...itemCount).map { index in
                    MenuItem(
                        id: "\(lineName.lowercased().replacingOccurrences(of: " ", with: "-"))-\(index)",
                        name: lineName == "Sides" && index == 2 ? "Garlic Green Beans" : "\(lineName) Item \(index)",
                        calories: 90 + (offset * 20) + index * 10,
                        nutrientValues: [
                            "calories": 90 + (offset * 20) + index * 10,
                            "g_protein": 3 + offset + index,
                            "g_carbs": 10 + offset + index * 2,
                            "g_fat": 2 + offset + index
                        ],
                        servingAmount: 4,
                        servingUnit: "oz"
                    )
                }

            return MenuLine(
                id: lineName.lowercased().replacingOccurrences(of: " ", with: "-"),
                name: lineName,
                items: items
            )
        }

        return NutrisliceMenu(
            lines: lines,
            nutrientNullRateByKey: [:]
        )
    }

    func completeOnboarding() {
        sanitizeStoredGoals()
        normalizeTrackingState()
        saveTrackingPreferences()
        seedWeightGoalFromCurrentProfileIfNeeded()
        saveWeightGoalState()
        scheduleAdaptiveWeightGoalEvaluation(force: true)
        syncInputFieldsToTrackedNutrients()
        selectedTab = .today
        onboardingPage = OnboardingPage.welcome.rawValue
        hasRequestedHealthDuringOnboarding = false
        hasCompletedOnboarding = true
        canopy.setup = CanopySetup()
    }

    func skipOnboarding() {
        sanitizeStoredGoals()
        normalizeTrackingState()
        saveTrackingPreferences()
        seedWeightGoalFromCurrentProfileIfNeeded()
        saveWeightGoalState()
        scheduleAdaptiveWeightGoalEvaluation(force: true)
        syncInputFieldsToTrackedNutrients()
        selectedTab = .today
        onboardingPage = OnboardingPage.welcome.rawValue
        hasRequestedHealthDuringOnboarding = false
        hasCompletedOnboarding = true
        canopy.setup = CanopySetup()
    }

    func handleHealthProfileChange(_ newProfile: HealthKitService.SyncedProfile?) {
        seedWeightGoalFromCurrentProfileIfNeeded()
        syncCurrentDayGoalArchive()
        scheduleCalibrationEvaluation()
        scheduleAdaptiveWeightGoalEvaluation()
    }

    func handleManualEnergyProfileChange() {
        syncCurrentDayGoalArchive()
        scheduleAdaptiveWeightGoalEvaluation(force: true)
        persistStateSnapshot()
        pushWatchSnapshot()
    }

    func requestUnifiedHealthAccessAndRefresh() async {
        await healthKitService.requestAccessAndRefresh()
        stepActivityService.refreshIfAuthorized()
        scheduleCalibrationEvaluation()
        scheduleAdaptiveWeightGoalEvaluation(force: true)
    }

    /// Once, for people who skipped the question in setup or finished setup before it had one.
    private func askToShareFoods() {
        foodSharingPromptTask?.cancel()
        guard AppUI.isCanopy, canOfferFoodSharing else { return }
        foodSharingPromptTask = Task {
            // Anything the app was opened for comes first. It's asked another time then.
            try? await Task.sleep(for: .seconds(1))
            // Another device may have answered already.
            for _ in 0..<20 where !Task.isCancelled && !hasBootstrappedCloudSync {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active, canOfferFoodSharing else { return }
            canopy.sheet = .shareFoods
        }
    }

    private var canOfferFoodSharing: Bool {
        selectedTab == .today && canopy.shownDay == nil && !isShowingModal && !FoodSharing.hasAnswered()
    }

    func handleScenePhaseChange(_ newPhase: ScenePhase) {
        if newPhase != .active { foodSharingPromptTask?.cancel() }
        AIJobAPI.sharedDefaults?.set(aiPortionMeasurementPreference.rawValue, forKey: AIJobAPI.portionPreferenceKey)
        if newPhase == .background {
            AppIconManager.applyOnLeaving(selectedAppIconChoice, themeRaw: appThemeStyleRaw)
            aiJobs.stopPolling()
            FoodSharing.sendIfNeeded()
            if WatchAppSyncService.shared.hasWatchApp { updateWatchFoods() }
        }
        guard newPhase == .active else { return }
        CanopyCooking.shared.refresh()
        CommonFoodsUpdate.checkIfDue()
        FoodSharing.sendIfNeeded()
        askToShareFoods()
        adoptBackgroundCalorieArchives()
        adoptShortcutLogs()
        applyCentralTimeTransitions(forceMenuReload: false)
        takeInWatchLogs()
        correctCompletedDayIfNeeded()
        stepActivityService.refreshIfAuthorized()
        startLiveInputTimeout()
        Task {
            await healthKitService.refreshIfPossible()
            await MainActor.run {
                scheduleCalibrationEvaluation()
            }
        }
        Task(priority: .utility) {
            await bootstrapCloudSync(trigger: .foreground)
        }
        syncCurrentDayGoalArchive()
        syncHistorySelection(preferToday: true)
        scheduleCalibrationEvaluation()
        syncSmartMealReminders()
        Task {
            await preloadMenuForNutrientDiscovery()
        }
        Task { await resumeAIJobs() }
        openPendingShortcutText()
    }

    func handleClockTick() {
        applyCentralTimeTransitions(forceMenuReload: false)
        correctCompletedDayIfNeeded()
        stepActivityService.refreshIfAuthorized()
        Task {
            await healthKitService.refreshIfPossible()
            await MainActor.run {
                scheduleCalibrationEvaluation()
            }
        }
        Task(priority: .utility) {
            await bootstrapCloudSync(trigger: .timer)
        }
        syncCurrentDayGoalArchive()
        scheduleCalibrationEvaluation()
        syncSmartMealReminders()
    }

    func bootstrapSmartMealReminders() {
        guard smartMealRemindersEnabled else {
            syncSmartMealReminders()
            return
        }

        SmartMealReminderService.shared.requestAuthorizationIfNeeded { granted in
            DispatchQueue.main.async {
                if !granted {
                    smartMealRemindersEnabled = false
                    return
                }
                syncSmartMealReminders()
            }
        }
    }

    func handleSmartMealRemindersPreferenceChange(_ isEnabled: Bool) {
        guard isEnabled else {
            syncSmartMealReminders()
            return
        }

        SmartMealReminderService.shared.requestAuthorizationIfNeeded { granted in
            DispatchQueue.main.async {
                if !granted {
                    smartMealRemindersEnabled = false
                    return
                }
                syncSmartMealReminders()
            }
        }
    }

    func syncSmartMealReminders() {
        SmartMealReminderService.shared.refreshReminders(
            enabled: smartMealRemindersEnabled,
            now: Date(),
            calendar: centralCalendar,
            dailyEntryArchive: dailyEntryArchive,
            todayDayIdentifier: todayDayIdentifier
        )
    }

    @ViewBuilder
    var activeTabContent: some View {
        Group {
            switch selectedTab {
            case .today:    AnyView(todayTabView)
            case .history:  AnyView(historyTabView)
            case .add:      AnyView(addTabView)
            case .profile:  AnyView(profileTabView)
            case .settings: AnyView(settingsTabView)
            }
        }
        .id(selectedTab)
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.18), value: selectedTab)
    }

    func updateKeyboardState(from notification: Notification) {
        let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let visibleHeight: CGFloat = {
            if notification.name == UIResponder.keyboardWillHideNotification {
                return 0
            }

            let screenBounds = UIScreen.main.bounds
            let overlapHeight = endFrame.intersection(screenBounds).height
            return max(0, overlapHeight)
        }()

        withAnimation(.easeOut(duration: duration)) {
            keyboardHeight = visibleHeight
            isKeyboardVisible = visibleHeight > 0
        }
    }
}
