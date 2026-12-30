// Calorie Tracker 2026

import SwiftUI
import Combine

extension ContentView {

    // The root is one very long chain of modifiers. Left as a single type it overflows the iPhone's
    // 1 MB main-thread stack at launch, though not the simulator's 8 MB, so its layers are type-erased.
    @ViewBuilder
    var body: some View {
        if AppUI.isCanopy {
            // Each Canopy tab has its own navigation stack.
            AnyView(rootHost).canopyPickedAppearance()
        } else {
            NavigationStack {
                rootHost
            }
        }
    }

    var rootHost: some View {
        AnyView(rootLifecycleHost)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                updateKeyboardState(from: notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { notification in
                updateKeyboardState(from: notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: AddOptionsShortcutRouter.requestNotificationName)) { _ in
                guard AddOptionsShortcutRouter.consumePendingOpenAddOptions() else { return }
                handleOpenAddOptionsShortcutRequest()
            }
            .onReceive(NotificationCenter.default.publisher(for: AddOptionsShortcutRouter.destinationNotificationName)) { _ in
                consumePendingShortcutDestination()
                openPendingShortcutText()
            }
            .onReceive(NotificationCenter.default.publisher(for: ShortcutLogSignal.notification)) { _ in
                adoptShortcutLogs()
            }
            .onReceive(NotificationCenter.default.publisher(for: WatchFoodStore.watchAppIsReady)) { _ in
                if WatchFoodStore().menuText == nil { updateWatchFoods() }
            }
            .onReceive(NotificationCenter.default.publisher(for: WatchFoodStore.didReceive)) { _ in
                if UIApplication.shared.applicationState == .active { takeInWatchLogs() }
            }
            .onOpenURL { url in
                handleWidgetDeepLink(url)
            }
    }

    @ViewBuilder
    var rootConditionalContent: some View {
        if isPCCMenuUITestMode {
            uiTestPCCMenuRoot
        } else if hasCompletedOnboarding, canopy.isShowingWhatsNew {
            AnyView(canopyWhatsNew)
        } else if hasCompletedOnboarding, canopy.isAskingForDetails {
            AnyView(canopyOnboarding)
        } else if hasCompletedOnboarding {
            AnyView(rootShellModalHost)
        } else if AppUI.isCanopy {
            AnyView(canopyOnboarding)
        } else {
            onboardingView
        }
    }

    var rootLifecycleHost: some View {
        AnyView(rootStateSyncHost)
            .onAppear(perform: handleOnAppear)
            .task(id: canCheckForMissingDetails) { await askForMissingDetails() }
            .onChange(of: entries) { _, _ in
                syncCurrentEntriesToArchive()
                recordEntryChanges()
                syncSmartMealReminders()
                pushWatchSnapshot()
            }
            .onChange(of: exercises) { _, _ in
                syncCurrentEntriesToArchive()
                syncCurrentDayGoalArchive()
                pushWatchSnapshot()
            }
            .onChange(of: healthKitService.todayWorkouts) { _, _ in
                syncCurrentDayGoalArchive()
                scheduleCalibrationEvaluation()
                pushWatchSnapshot()
            }
            .onChange(of: healthKitService.freshDataDayIdentifier) { _, _ in
                syncCurrentDayGoalArchive()
                pushWatchSnapshot()
            }
            .onChange(of: scenePhase) { _, newPhase in
                handleScenePhaseChange(newPhase)
                if newPhase == .active {
                    WidgetSnapshotStore.redraw()
                    pushWatchSnapshot()
                }
            }
            .onChange(of: aiJobs.requestedReviewID) { _, _ in
                handleAIJobReviewRequest()
            }
            .onChange(of: isUpdatingAIReview) { wasUpdating, isUpdating in
                if wasUpdating, !isUpdating { refreshAIReview() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                guard scenePhase == .active else { return }
                handleClockTick()
                startLiveInputTimeout()
                pushWatchSnapshot()
            }
            .onReceive(clockTimer) { _ in
                handleClockTick()
                pushWatchSnapshot()
            }
    }

    var rootManualEnergyProfileSyncHost: some View {
        AnyView(rootPreferenceHost)
            .onChange(of: storedManualProfileAge) { _, _ in
                handleManualEnergyProfileChange()
            }
            .onChange(of: storedManualProfileSexRaw) { _, _ in
                handleManualEnergyProfileChange()
            }
            .onChange(of: storedManualProfileHeightFeet) { _, _ in
                handleManualEnergyProfileChange()
            }
            .onChange(of: storedManualProfileHeightInches) { _, _ in
                handleManualEnergyProfileChange()
            }
            .onChange(of: storedManualProfileWeightPounds) { _, _ in
                handleManualEnergyProfileChange()
            }
    }

    var rootStateSyncHost: some View {
        AnyView(rootManualEnergyProfileSyncHost)
            .onChange(of: healthKitService.profile) { _, newProfile in
                handleHealthProfileChange(newProfile)
            }
            .onChange(of: storedDeficitCalories) { _, _ in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                pushWatchSnapshot()
            }
            .onChange(of: useWeekendDeficit) { _, _ in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                pushWatchSnapshot()
            }
            .onChange(of: storedWeekendDeficitCalories) { _, _ in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                pushWatchSnapshot()
            }
            .onChange(of: differentGoalDays) { _, _ in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                pushWatchSnapshot()
            }
            .onChange(of: smartMealRemindersEnabled) { _, newValue in
                handleSmartMealRemindersPreferenceChange(newValue)
            }
            .onChange(of: goalTypeRaw) { oldValue, newValue in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                pushWatchSnapshot()
            }
            .onChange(of: caloriePlanningModeRaw) { _, _ in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                scheduleCalibrationEvaluation(force: true)
                scheduleAdaptiveWeightGoalEvaluation(force: true)
                pushWatchSnapshot()
            }
            .onChange(of: storedSurplusCalories) { _, _ in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                pushWatchSnapshot()
            }
            .onChange(of: storedFixedGoalCalories) { _, _ in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                pushWatchSnapshot()
            }
            .onChange(of: storedManualBMRCalories) { _, _ in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                pushWatchSnapshot()
            }
            .onChange(of: bmrSourceRaw) { _, _ in
                syncCurrentDayGoalArchive()
                persistStateSnapshot()
                pushWatchSnapshot()
            }
            .onChange(of: stepActivityService.reading) { _, _ in
                syncCurrentDayGoalArchive()
                pushWatchSnapshot()
            }
    }

    var rootConditionalContentWithRecipes: some View {
        AnyView(rootConditionalContent)
            .onChange(of: recipes) { _, _ in
                saveRecipes()
                recordRecipeChanges()
            }
    }

    var rootPreferenceHost: some View {
        AnyView(rootConditionalContentWithRecipes)
            .onChange(of: trackedNutrientKeys) { _, _ in
                normalizeTrackingState()
                saveTrackingPreferences()
                syncInputFieldsToTrackedNutrients()
                syncWidgetSnapshot()
            }
            .onChange(of: nutrientGoals) { _, _ in
                saveTrackingPreferences()
                syncWidgetSnapshot()
            }
            .onChange(of: proteinPerPound) { _, _ in
                persistStateSnapshot()
            }
            .onChange(of: healthWeighIns) { _, _ in
                followWeightWithProteinGoal()
            }
            .onChange(of: resolvedBMRProfile?.weightPounds) { _, _ in
                followWeightWithProteinGoal()
            }
            .onChange(of: quickAddFoods) { _, _ in
                saveQuickAddFoods()
                recordSavedFoodChanges()
            }
            .onChange(of: selectedAppIconChoiceRaw) { _, newValue in
                AppIconManager.apply(AppIconChoice(rawValue: newValue) ?? .standard, themeRaw: appThemeStyleRaw)
                syncWidgetSnapshot()
                persistStateSnapshot()
            }
            .onChange(of: aiPortionMeasurementPreferenceRaw) { _, newValue in
                if AIPortionMeasurementPreference(rawValue: newValue) == nil {
                    aiPortionMeasurementPreferenceRaw = AIPortionMeasurementPreference.preferWeight.rawValue
                }
                persistStateSnapshot()
            }
            .onChange(of: appThemeStyleRaw) { _, newTheme in
                guard selectedAppIconChoice == .standard else { return }
                AppIconManager.apply(.standard, themeRaw: newTheme)
            }
            .onChange(of: venueMenus) { _, _ in
                normalizeTrackingState()
                saveTrackingPreferences()
                syncInputFieldsToTrackedNutrients()
                pushWatchSnapshot()
            }
            .onChange(of: onboardingPage) { _, newPage in
                guard !hasCompletedOnboarding, newPage == OnboardingPage.nutrients.rawValue else { return }
                normalizeTrackingState()
                saveTrackingPreferences()
                syncInputFieldsToTrackedNutrients()
            }
            .onChange(of: cloudSyncPayload) { oldPayload, newPayload in
                handleCloudSyncPayloadChange(oldPayload: oldPayload, newPayload: newPayload)
                if !isApplyingCloudSync {
                    persistStateSnapshot()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cloudKitAppStateDidChange)) { notification in
                let delivery = notification.object as? CloudSyncPushDelivery
                Task(priority: .utility) {
                    let result = await bootstrapCloudSync(trigger: .push)
                    delivery?.finish(result)
                }
            }
    }

    @ViewBuilder
    var rootShellBase: some View {
        if AppUI.isCanopy {
            AnyView(canopyShell)
        } else {
            appChrome
                // Keep the floating tab bar fixed when keyboard appears.
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .canopySheet(item: $recipeImport) { request in
                    RecipeImportView(request: request, load: importedRecipe) { recipe in
                        RecipeEditorSheet(
                            recipe: recipe,
                            quickAddFoods: quickAddFoods,
                            loggedEntries: dailyEntryArchive.values.flatMap { $0 },
                            trackedNutrientKeys: trackedNutrientKeys,
                            surfacePrimary: surfacePrimary,
                            surfaceSecondary: surfaceSecondary,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                            accent: accent,
                            onSave: {
                                recipes.insert($0, at: 0)
                                finishRecipeImport(request)
                            }
                        )
                    }
                }
        }
    }

    var onboardingView: some View {
        OnboardingFlowView(
            currentPage: $onboardingPage,
            caloriePlanningModeRaw: $caloriePlanningModeRaw,
            weightGoalState: $weightGoalState,
            deficitCalories: $storedDeficitCalories,
            goalTypeRaw: $goalTypeRaw,
            surplusCalories: $storedSurplusCalories,
            fixedGoalCalories: $storedFixedGoalCalories,
            manualBMRCalories: $storedManualBMRCalories,
            bmrSourceRaw: $bmrSourceRaw,
            manualProfileAge: $storedManualProfileAge,
            manualProfileSexRaw: $storedManualProfileSexRaw,
            manualProfileHeightFeet: $storedManualProfileHeightFeet,
            manualProfileHeightInches: $storedManualProfileHeightInches,
            manualProfileWeightPounds: $storedManualProfileWeightPounds,
            trackedNutrientKeys: $trackedNutrientKeys,
            nutrientGoals: $nutrientGoals,
            availableNutrients: availableNutrients,
            healthAuthorizationState: healthKitService.authorizationState,
            healthProfile: healthKitService.profile,
            hasRequestedHealthAccess: hasRequestedHealthDuringOnboarding,
            backgroundTop: backgroundTop,
            backgroundBottom: backgroundBottom,
            surfacePrimary: surfacePrimary,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
            accent: accent,
            onRequestHealthAccess: {
                Task {
                    await requestUnifiedHealthAccessAndRefresh()
                    await MainActor.run {
                        hasRequestedHealthDuringOnboarding = true
                    }
                }
            },
            onSkip: skipOnboarding,
            onFinish: completeOnboarding
        )
    }

    var rootShellSheetHost: some View {
        AnyView(rootShellBase)
            .sheet(isPresented: $isMenuSheetPresented, onDismiss: clearMenuSelection) {
                menuSheet
            }
            .sheet(isPresented: $isUSDASearchPresented) {
                usdaSearchSheet
            }
            .canopySheet(item: Binding(
                // Over Canopy's scanner, the scanner opens it.
                get: { canopy.isScanning ? nil : foodReviewItem },
                set: { foodReviewItem = $0 }
            ), onDismiss: closedFoodReview) { context in
                if AppUI.isCanopy {
                    AnyView(canopyFoodReview(context))
                } else {
                    foodReviewSheet(item: context)
                }
            }
            .sheet(isPresented: $isExpandedHistoryChartPresented) {
                if AppUI.isCanopy {
                    AnyView(CanopySheet(closesWithDone: true) { canopyCalorieTrends })
                } else {
                    expandedHistoryChartSheet
                }
            }
            .sheet(isPresented: $isWeightChangeComparisonPresented) {
                if AppUI.isCanopy {
                    AnyView(CanopySheet(closesWithDone: true) { canopyWeightChange })
                } else {
                    weightChangeComparisonSheet
                }
            }
            .sheet(item: $presentedHistoryDaySummary) { summary in
                if AppUI.isCanopy {
                    AnyView(CanopySheet(closesWithDone: true) { canopyDaySummary(summary) })
                } else {
                    historyDayDetailSheet(summary: summary)
                }
            }
            .canopySheet(item: $editingEntry) { entry in
                if AppUI.isCanopy {
                    AnyView(canopyEditEntry(entry))
                } else {
                    editEntrySheet(entry: entry)
                }
            }
            .canopySheet(item: $foodLogEntryPickerContext) { context in
                foodLogEntryPickerSheet(
                    initialContext: context,
                    context: $foodLogEntryPickerContext
                )
            }
            .sheet(item: $aiDetailsRequest) { request in
                AIDetailsSheet(
                    title: "Add details",
                    loadPhoto: { await aiJobs.firstPhoto(for: request.id) }
                ) { aiJobs.addDetails($0, to: request.id) }
            }
            .fullScreenCover(item: canopyCameraPage) { page in
                switch page {
                case let .photo(source): aiFoodPhotoCapture(source)
                case .barcode: AnyView(canopyScanner)
                }
            }
            .canopyReviewCover(isPresented: Binding(
                get: { aiPhotoItems != nil },
                set: { if !$0 { clearAIPhotoMultiItemState() } }
            )) {
                if AppUI.isCanopy, let items = aiPhotoItems {
                    AnyView(canopyEstimateReview(
                        items, oz: aiPhotoOzByItemId, baseOz: aiPhotoBaseOzByItemId,
                        meal: genericMealGroup(for: aiReviewSentAt ?? Date()), clear: clearAIPhotoMultiItemState
                    ))
                } else if let items = aiPhotoItems {
                    PlateEstimateResultView(
                        items: items,
                        ozByItemId: $aiPhotoOzByItemId,
                        baseOzByItemId: aiPhotoBaseOzByItemId,
                        trackedNutrientKeys: trackedNutrientKeys,
                        mealGroup: genericMealGroup(for: Date()),
                        onConfirm: { pairs in
                            addAIPhotoItemsWithPortions(pairs)
                            finishAIJobReview()
                            clearAIPhotoMultiItemState()
                        },
                        onDismiss: {
                            cancelAIJobReview()
                            clearAIPhotoMultiItemState()
                        },
                        onAddToQuickAdd: { food in
                            addMenuItemToQuickAdd(food)
                        },
                        quickAddFoodNames: Set(quickAddFoods.map(\.name)),
                        isUpdating: isUpdatingAIReview,
                        updateError: aiReviewError,
                        onAddDetails: canAddDetailsToAIReview ? { addDetailsToAIReview($0, foods: $1) } : nil
                    )
                }
            }
            .canopyReviewCover(isPresented: Binding(
                get: { aiTextPlateItems != nil },
                set: { if !$0 { clearAITextPlateState() } }
            )) {
                if AppUI.isCanopy, let items = aiTextPlateItems {
                    AnyView(canopyEstimateReview(
                        items, oz: aiTextOzByItemId, baseOz: aiTextBaseOzByItemId,
                        meal: genericMealGroup(for: aiReviewSentAt ?? Date()), clear: clearAITextPlateState
                    ))
                } else if let items = aiTextPlateItems {
                    PlateEstimateResultView(
                        items: items,
                        ozByItemId: $aiTextOzByItemId,
                        baseOzByItemId: aiTextBaseOzByItemId,
                        trackedNutrientKeys: trackedNutrientKeys,
                        mealGroup: genericMealGroup(for: Date()),
                        onConfirm: { pairs in
                            addAITextItemsWithPortions(pairs)
                            finishAIJobReview()
                            clearAITextPlateState()
                        },
                        onDismiss: {
                            cancelAIJobReview()
                            clearAITextPlateState()
                        },
                        onAddToQuickAdd: { food in
                            addMenuItemToQuickAdd(food)
                        },
                        quickAddFoodNames: Set(quickAddFoods.map(\.name)),
                        isUpdating: isUpdatingAIReview,
                        updateError: aiReviewError,
                        onAddDetails: canAddDetailsToAIReview ? { addDetailsToAIReview($0, foods: $1) } : nil
                    )
                }
            }
            .canopyReviewCover(isPresented: Binding(
                get: { aiPlateReview != nil },
                set: { if !$0 { aiPlateReview = nil } }
            )) {
                if AppUI.isCanopy, let review = aiPlateReview {
                    AnyView(canopyEstimateReview(
                        review.items, oz: review.ozByItemId, baseOz: review.baseOzByItemId,
                        meal: review.mealGroup, clear: { aiPlateReview = nil }
                    ))
                } else if let review = aiPlateReview {
                    PlateEstimateResultView(
                        items: review.items,
                        ozByItemId: Binding(
                            get: { aiPlateReview?.ozByItemId ?? [:] },
                            set: { aiPlateReview?.ozByItemId = $0 }
                        ),
                        baseOzByItemId: review.baseOzByItemId,
                        trackedNutrientKeys: trackedNutrientKeys,
                        mealGroup: review.mealGroup,
                        onConfirm: { pairs in
                            addMenuItemsWithPortions(pairs, mealGroup: review.mealGroup)
                            finishAIJobReview()
                            aiPlateReview = nil
                        },
                        onDismiss: {
                            cancelAIJobReview()
                            aiPlateReview = nil
                        }
                    )
                }
            }
            .sheet(isPresented: $isSmartLogChatPresented) {
                SmartLogChatSheet(
                    requestStore: smartLogChatStore,
                    reviewItems: $aiChatPlateItems,
                    reviewOzByItemId: $aiChatOzByItemId,
                    reviewBaseOzByItemId: $aiChatBaseOzByItemId,
                    trackedNutrientKeys: trackedNutrientKeys,
                    mealGroup: genericMealGroup(for: Date()),
                    quickAddFoodNames: Set(quickAddFoods.map(\.name)),
                    portionMeasurementPreference: aiPortionMeasurementPreference,
                    onReviewDraft: { result in
                        presentAIChatPlateResults(result)
                    },
                    onConfirmReview: { pairs in
                        addAIChatItemsWithPortions(pairs)
                        clearAIChatPlateState()
                    },
                    onDismissReview: {
                        clearAIChatPlateState()
                    },
                    onAddToQuickAdd: { food in
                        addMenuItemToQuickAdd(food)
                    }
                )
            }
    }

    var rootShellModalHost: some View {
        AnyView(rootShellSheetHost)
            .sheet(isPresented: $isQuickAddManagerPresented) {
                quickAddManagerSheet
            }
            .sheet(isPresented: $isQuickAddPickerPresented) {
                quickAddPickerSheet
            }
            .sheet(isPresented: $isAddExerciseSheetPresented) {
                if AppUI.isCanopy {
                    CanopySheet {
                        CanopyExerciseView(
                            weightPounds: resolvedBMRProfile?.weightPounds ?? 170,
                            last: canopyLastExercise,
                            onAdd: addExercise
                        )
                    }
                } else {
                    AddExerciseSheet(
                        weightPounds: resolvedBMRProfile?.weightPounds ?? 170,
                        surfacePrimary: surfacePrimary,
                        surfaceSecondary: surfaceSecondary,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        accent: accent,
                        onAdd: addExercise
                    )
                }
            }
            .sheet(isPresented: $isAddDestinationPickerPresented) {
                addDestinationPickerSheet
            }
            .sheet(isPresented: $isResetConfirmationPresented) {
                resetTodaySheet
            }
    }

    func closedFoodReview() {
        guard foodReviewItem == nil else { return }
        resetFoodReviewState()
        cancelAIJobReview()
        hasScannedBarcodeInCurrentSheet = false
    }

    func addExercise(_ draft: AddExerciseDraft) {
        guard isCurrentDevicePrimaryHealthSource else { return }
        let reclassifiedWalkingCalories: Int
        if draft.exerciseType == .running {
            let walkingEquivalent = ExerciseCalorieService.walkingEquivalentCalories(
                type: draft.exerciseType,
                durationMinutes: draft.durationMinutes,
                distanceMiles: draft.distanceMiles,
                weightPounds: resolvedBMRProfile?.weightPounds ?? 170
            )
            let availableWalkingCalories = max(activityCaloriesToday - reclassifiedWalkingCaloriesToday, 0)
            reclassifiedWalkingCalories = min(walkingEquivalent, availableWalkingCalories)
        } else {
            reclassifiedWalkingCalories = 0
        }

        let entry = ExerciseEntry(
            id: UUID(),
            exerciseType: draft.exerciseType,
            customName: draft.customName,
            durationMinutes: draft.durationMinutes,
            distanceMiles: draft.distanceMiles,
            calories: draft.calories,
            reclassifiedWalkingCalories: reclassifiedWalkingCalories,
            createdAt: Date()
        )
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            exercises.append(entry)
        }
        if AppUI.isCanopy {
            confirmCanopyLog(1) { removeCanopyExercise(entry.id) }
        }
    }

    var addDestinationPickerSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                Text("Add Food")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(textPrimary)

                Spacer()

                Button {
                    isAddDestinationPickerPresented = false
                    Haptics.selection()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(textSecondary)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(surfaceSecondary.opacity(0.95)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close add food options")
            }

            VStack(spacing: 12) {
                Button {
                    openAddDestination(.pccMenu)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: AddDestination.pccMenu.iconName)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(accent)
                        Text(AddDestination.pccMenu.title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(textPrimary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(surfaceSecondary.opacity(0.95))
                    )
                }
                .buttonStyle(.plain)

                Button {
                    openAddDestination(.manualEntry)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: AddDestination.manualEntry.iconName)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(accent)
                        Text(AddDestination.manualEntry.title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(textPrimary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(surfaceSecondary.opacity(0.95))
                    )
                }
                .buttonStyle(.plain)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    addDestinationSquareButton(title: "Search Foods", icon: "magnifyingglass") {
                        openAddDestination(.usdaSearch)
                    }

                    addDestinationSquareButton(title: "Scan Barcode", icon: "barcode.viewfinder") {
                        openBarcodeScannerFromPicker()
                    }

                    addDestinationSquareButton(title: "Smart Log", icon: "sparkles") {
                        openAddDestination(.aiPhoto)
                    }

                    addDestinationSquareButton(title: "Quick Add", icon: "bolt.fill") {
                        openAddDestination(.quickAdd)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .presentationDetents([.height(428)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground(surfacePrimary)
    }

    func addDestinationSquareButton(
        title: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(textPrimary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .center)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(surfaceSecondary.opacity(0.95))
            )
        }
        .buttonStyle(.plain)
    }

    var resetTodaySheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Reset today?")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(textPrimary)

                Text("This will remove all food and exercise entries logged today.")
                    .font(.subheadline)
                    .foregroundStyle(textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 12) {
                Button(role: .destructive) {
                    isResetConfirmationPresented = false
                    resetTodayLog()
                } label: {
                    Text("Reset Today")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Color.red)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    isResetConfirmationPresented = false
                } label: {
                    Text("Cancel")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(surfaceSecondary.opacity(0.95))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .presentationDetents([.height(240)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground(surfacePrimary)
    }

    var appChrome: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [backgroundTop, backgroundBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            activeTabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Moves each tab's own bottom clearance, and any button resting on it, above the status card.
                .padding(.bottom, aiJobStatusCardHeight)

            topSafeAreaShield

            aiJobStatusCard

            feedbackToast

            bottomTabBar

            embeddedMenuAIPopupOverlay
        }
        .animation(.easeInOut(duration: 0.18), value: isEmbeddedMenuAIPopupPresented)
        .animation(.easeInOut(duration: 0.25), value: aiJobs.jobs)
        .animation(.easeInOut(duration: 0.25), value: aiJobStatusCardHeight)
    }

    /// Height of the floating tab bar.
    static let bottomTabBarClearance: CGFloat = 92

    var topSafeAreaShield: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [backgroundTop.opacity(0.98), backgroundTop.opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: proxy.safeAreaInsets.top + 12)

                Spacer()
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    var feedbackToast: some View {
        VStack {
            Spacer()

            if let barcodeErrorToastMessage, selectedAddDestination != .barcode {
                barcodeErrorToastView
            } else if isQuickAddSaveConfirmationPresented {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(accent)
                        .symbolEffect(.bounce, value: isQuickAddSaveConfirmationPresented)
                    Text("Added to Quick Add")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 13)
                .background(
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: accent.opacity(0.22), radius: 20, y: 8)
                .shadow(color: Color.black.opacity(0.18), radius: 8, y: 4)
                .padding(.bottom, 124)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.88)),
                        removal: .move(edge: .bottom).combined(with: .opacity)
                    )
                )
            } else if isAddConfirmationPresented {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(accent)
                        .symbolEffect(.bounce, value: isAddConfirmationPresented)
                    Text("Added")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 13)
                .background(
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: accent.opacity(0.22), radius: 20, y: 8)
                .shadow(color: Color.black.opacity(0.18), radius: 8, y: 4)
                .padding(.bottom, 124)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.88)),
                        removal: .move(edge: .bottom).combined(with: .opacity)
                    )
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
        .allowsHitTesting(false)
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: isAddConfirmationPresented)
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: isQuickAddSaveConfirmationPresented)
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: barcodeErrorToastMessage)
    }

    var barcodeErrorToastView: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Color(red: 0.604, green: 0.533, blue: 0.471))
            Text(barcodeErrorToastMessage ?? "Barcode lookup failed.")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(textPrimary)
                .lineLimit(2)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.2), radius: 18, y: 8)
        .padding(.bottom, 124)
        .transition(
            .asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.88)),
                removal: .move(edge: .bottom).combined(with: .opacity)
            )
        )
    }

    @ViewBuilder
    var embeddedMenuAIPopupOverlay: some View {
        if isEmbeddedMenuAIPopupPresented {
            ZStack {
                Color.black
                    .opacity(0.28)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isEmbeddedMenuAIPopupPresented = false
                        }
                    }

                embeddedMenuAIPopupCard
            }
            .allowsHitTesting(true)
        }
    }

    var embeddedMenuAIPopupCard: some View {
        VStack {
            Spacer()

            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AI portion estimation")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(textPrimary)
                    Text("Add a plate photo from camera or library.")
                        .font(.body)
                        .foregroundStyle(textSecondary)
                }

                VStack(spacing: 12) {
                    embeddedMenuAIPopupButton(title: "Use camera") {
                        embeddedMenuRequestedAIPickerSource = .camera
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isEmbeddedMenuAIPopupPresented = false
                        }
                    }

                    embeddedMenuAIPopupButton(title: "Choose from library") {
                        embeddedMenuRequestedAIPickerSource = .photoLibrary
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isEmbeddedMenuAIPopupPresented = false
                        }
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(surfacePrimary.opacity(0.98))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(textSecondary.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
            .padding(.horizontal, 24)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func embeddedMenuAIPopupButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    Capsule(style: .continuous)
                        .fill(surfaceSecondary.opacity(0.96))
                )
        }
        .buttonStyle(.plain)
    }

    var menuSheet: some View {
        menuPage(onClose: nil, bottomOverlayClearance: 0)
    }

    func menuPage(
        onClose: (() -> Void)?,
        bottomOverlayClearance: CGFloat,
        onRequestExternalAIPopup: (() -> Void)? = nil,
        requestedExternalAIPickerSource: PlateImagePickerView.Source? = nil,
        clearRequestedExternalAIPickerSource: @escaping () -> Void = {}
    ) -> some View {
        MenuSheetView(
            menu: currentMenu,
            venue: selectedMenuVenue,
            sourceTitle: selectedMenuVenue.title,
            mealTitle: selectedMenuType.title,
            selectedMenuType: selectedMenuType,
            availableMenuTypes: menuService.allMenuTypes,
            trackedNutrientKeys: trackedNutrientKeys,
            selectedItemQuantities: Binding(
                get: { menuQuantities(for: selectedMenuVenue, menuType: selectedMenuType) },
                set: { newValue in
                    setMenuQuantities(newValue, for: selectedMenuVenue, menuType: selectedMenuType)
                }
            ),
            selectedItemMultipliers: Binding(
                get: { menuMultipliers(for: selectedMenuVenue, menuType: selectedMenuType) },
                set: { newValue in
                    setMenuMultipliers(newValue, for: selectedMenuVenue, menuType: selectedMenuType)
                }
            ),
            isLoading: isMenuLoading,
            errorMessage: currentMenuError,
            onRetry: {
                await loadMenuFromFirebase()
            },
            onAddSelected: {
                addSelectedMenuItems()
            },
            onPhotoPlate: { items, imageData in
                handlePhotoPlate(items: items, imageData: imageData)
            },
            onVenueChange: { newVenue in
                switchMenuToVenue(newVenue)
            },
            onMenuTypeChange: { newMenuType in
                switchMenuToMealType(newMenuType)
            },
            onClose: onClose,
            bottomOverlayClearance: bottomOverlayClearance,
            onRequestExternalAIPopup: onRequestExternalAIPopup,
            requestedExternalAIPickerSource: requestedExternalAIPickerSource,
            clearRequestedExternalAIPickerSource: clearRequestedExternalAIPickerSource,
            onAddToQuickAdd: { food in
                addMenuItemToQuickAdd(food)
            },
            quickAddFoodNames: Set(quickAddFoods.map(\.name))
        )
    }

    var pccMenuPage: some View {
        menuPage(
            onClose: nil,
            bottomOverlayClearance: 0,
            onRequestExternalAIPopup: {
                isEmbeddedMenuAIPopupPresented = true
            },
            requestedExternalAIPickerSource: embeddedMenuRequestedAIPickerSource,
            clearRequestedExternalAIPickerSource: {
                embeddedMenuRequestedAIPickerSource = nil
            }
        )
        .safeAreaInset(edge: .bottom) {
            Color.clear
                .frame(height: Self.embeddedMenuBottomClearance)
        }
    }

    var quickAddManagerSheet: some View {
        QuickAddManagerView(
            quickAddFoods: $quickAddFoods,
            trackedNutrientKeys: trackedNutrientKeys,
            storedVenueMenus: venueMenus,
            surfacePrimary: surfacePrimary,
            surfaceSecondary: surfaceSecondary,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
            accent: accent
        )
    }

    var quickAddPickerSheet: some View {
        QuickAddPickerView(
            quickAddFoods: $quickAddFoods,
            recipes: $recipes,
            loggedEntries: dailyEntryArchive.values.flatMap { $0 } + entries,
            surfacePrimary: surfacePrimary,
            surfaceSecondary: surfaceSecondary,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
            accent: accent,
            trackedNutrientKeys: trackedNutrientKeys,
            onAddSelected: { selections in
                addQuickAddFoods(selections, dismissPickerAfterAdd: true)
            },
            onLogRecipe: { recipe in
                logRecipe(recipe)
            },
            onSearchFoodsForRecipe: { query in
                try await searchFoodsAcrossSources(query: query).map { result in
                    QuickAddFood(
                        id: UUID(),
                        name: result.name,
                        calories: result.calories,
                        nutrientValues: result.nutrientValues,
                        servingAmount: result.servingAmount,
                        servingUnit: result.servingUnit,
                        createdAt: Date()
                    )
                }
            },
            onLookupBarcodeForRecipe: { barcode in
                let product = try await openFoodFactsService.fetchProduct(for: barcode)
                return QuickAddFood(
                    id: UUID(),
                    name: product.name,
                    calories: product.calories,
                    nutrientValues: product.nutrientValues,
                    servingAmount: product.servingAmount,
                    servingUnit: product.servingUnit,
                    createdAt: Date()
                )
            },
            onManage: {
                presentQuickAddManagerFromPicker()
            },
            onClose: nil,
            showsStandaloneChrome: true
        )
    }

    func editEntrySheet(entry: MealEntry) -> some View {
        Group {
            if let recipe = entry.loggedRecipe {
                LoggedRecipeEntryEditSheet(
                    entry: entry,
                    recipe: recipe,
                    quickAddFoods: quickAddFoods,
                    loggedEntries: dailyEntryArchive.values.flatMap { $0 } + entries,
                    onSearchFoods: { query in
                        try await searchFoodsAcrossSources(query: query).map { result in
                            QuickAddFood(
                                id: UUID(),
                                name: result.name,
                                calories: result.calories,
                                nutrientValues: result.nutrientValues,
                                servingAmount: result.servingAmount,
                                servingUnit: result.servingUnit,
                                createdAt: Date()
                            )
                        }
                    },
                    onLookupBarcode: { barcode in
                        let product = try await openFoodFactsService.fetchProduct(for: barcode)
                        return QuickAddFood(
                            id: UUID(),
                            name: product.name,
                            calories: product.calories,
                            nutrientValues: product.nutrientValues,
                            servingAmount: product.servingAmount,
                            servingUnit: product.servingUnit,
                            createdAt: Date()
                        )
                    },
                    trackedNutrientKeys: trackedNutrientKeys,
                    surfacePrimary: surfacePrimary,
                    surfaceSecondary: surfaceSecondary,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                    accent: accent,
                    onSave: { updatedEntry in
                        updateEntry(updatedEntry)
                    }
                )
            } else {
                EditMealEntrySheet(
                    entry: entry,
                    editableNutrients: editableNutrients(for: entry),
                    trackedNutrientKeys: trackedNutrientKeys,
                    initialMealGroup: entry.mealGroup,
                    surfacePrimary: surfacePrimary,
                    surfaceSecondary: surfaceSecondary,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                    accent: accent,
                    onSave: { updatedEntry in
                        updateEntry(updatedEntry)
                    }
                )
            }
        }
    }

    func foodLogEntryPickerSheet(initialContext: FoodLogEntryPickerContext, context: Binding<FoodLogEntryPickerContext?>) -> some View {
        let resolvedContext = context.wrappedValue ?? initialContext
        let pickerTitle = resolvedContext.title
        let pickerEntries = resolvedContext.entries

        return NavigationStack {
            List {
                Section {
                    ForEach(pickerEntries.sorted { $0.createdAt > $1.createdAt }) { entry in
                        Button {
                            foodLogEntryPickerContext = nil
                            DispatchQueue.main.async {
                                editingEntry = entry
                            }
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(textPrimary)
                                    Text(entry.createdAt.formatted(date: .omitted, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(textSecondary)
                                }

                                Spacer()

                                Text("\(entry.calories) cal")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(textSecondary)
                                    .monospacedDigit()
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(surfacePrimary)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                deleteEntry(entry)
                                let remainingEntries = pickerEntries.filter { $0.id != entry.id }
                                if remainingEntries.isEmpty {
                                    foodLogEntryPickerContext = nil
                                } else {
                                    context.wrappedValue?.entries = remainingEntries
                                }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                    }
                } header: {
                    Text("Choose an entry to edit")
                        .foregroundStyle(textSecondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(surfaceSecondary.ignoresSafeArea())
            .navigationTitle(pickerTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.height(280), .large])
        .presentationDragIndicator(.visible)
    }


    var bottomTabBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            tabBarButton(for: .today)
            tabBarButton(for: .history)
            tabBarButton(for: .add, isCenter: true)
            tabBarButton(for: .profile)
            tabBarButton(for: .settings)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(appThemeStyleRaw == AppThemeStyle.blueprint.rawValue
                    ? surfacePrimary.opacity(0.94)
                    : Color(red: 0.13, green: 0.13, blue: 0.14).opacity(0.97))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.30), radius: 24, x: 0, y: 10)
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            Color.clear
                .frame(height: 1)
                .accessibilityIdentifier("app.bottomTabBar.topEdge")
        }
    }

    func tabBarButton(for tab: AppTab, isCenter: Bool = false) -> some View {
        let isSelected = selectedTab == tab

        return Button {
            if tab == .add {
                presentAddDestinationPicker()
            } else {
                if selectedTab == .add, selectedAddDestination == .pccMenu {
                    clearMenuSelection()
                }
                clearAITextMealState()
                selectedTab = tab
            }
            Haptics.selection()
        } label: {
            VStack(spacing: isCenter ? 0 : 6) {
                if isCenter {
                    Image(systemName: tab.iconName)
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(accent)
                                .shadow(color: isSelected ? accent.opacity(0.42) : accent.opacity(0.18), radius: 16, x: 0, y: 8)
                        )
                        .offset(y: 4)
                } else {
                    Image(systemName: isSelected ? tab.activeIconName : tab.iconName)
                        .font(.system(size: 22, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? accent : textSecondary)

                    Text(tab.label)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                        .tracking(0.2)
                        .foregroundStyle(isSelected ? accent : textSecondary)

                    // Selection pip
                    Circle()
                        .fill(accent)
                        .frame(width: 4, height: 4)
                        .opacity(isSelected ? 1 : 0)
                        .scaleEffect(isSelected ? 1 : 0.3)
                        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: isSelected)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        // Prevent implicit fade/transition on selection color changes.
        .transaction { txn in
            txn.animation = nil
        }
    }


}
