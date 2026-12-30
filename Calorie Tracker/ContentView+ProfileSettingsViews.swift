// Calorie Tracker 2026

import HealthKit
import SwiftUI
import UniformTypeIdentifiers

extension ContentView {

    @ViewBuilder
    var profileTabView: some View {
        if isCurrentDevicePrimaryHealthSource {
            editableProfileTabView
        } else {
            List {
                LabeledContent("Calories today", value: displayedCalorieGoal?.formatted() ?? "—")
                LabeledContent("Goal type", value: goalTypeForDay(todayDayIdentifier).title)
                ForEach(activeNutrients) { nutrient in
                    LabeledContent(nutrient.name, value: "\(goalForNutrient(nutrient.key).formatted()) \(nutrient.unit)")
                }
                Text("Edit goals on your primary device.")
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Goals")
        }
    }

    private var editableProfileTabView: some View {
        VStack(alignment: .leading, spacing: 0) {
            tabHeader(title: "Profile", subtitle: "Calorie and nutrient goals")
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 6)

            ScrollView {
                VStack(spacing: 14) {
                    ProfileGoalsView(
                        caloriePlanningModeRaw: $caloriePlanningModeRaw,
                        weightGoalState: Binding(
                            get: { weightGoalState },
                            set: { newValue in
                                weightGoalState = newValue
                                saveWeightGoalState()
                                scheduleAdaptiveWeightGoalEvaluation(force: true)
                                if caloriePlanningMode == .weightGoal {
                                    syncCurrentDayGoalArchive()
                                }
                            }
                        ),
                        deficitCalories: $storedDeficitCalories,
                        goalTypeRaw: $goalTypeRaw,
                        surplusCalories: $storedSurplusCalories,
                        fixedGoalCalories: $storedFixedGoalCalories,
                        useWeekendDeficit: $useWeekendDeficit,
                        weekendDeficitCalories: $storedWeekendDeficitCalories,
                        trackedNutrientKeys: trackedNutrientKeys,
                        nutrientGoals: $nutrientGoals,
                        healthAuthorizationState: healthKitService.authorizationState,
                        healthProfile: effectiveHealthProfile,
                        isUsingSyncedHealthFallback: isUsingSyncedHealthFallback,
                        syncedHealthSourceLabel: syncedHealthSourceDeviceType == .iphone ? "iPhone" : nil,
                        bmrSourceRaw: $bmrSourceRaw,
                        manualBMRCalories: $storedManualBMRCalories,
                        manualProfileAge: $storedManualProfileAge,
                        manualProfileSexRaw: $storedManualProfileSexRaw,
                        manualProfileHeightFeet: $storedManualProfileHeightFeet,
                        manualProfileHeightInches: $storedManualProfileHeightInches,
                        manualProfileWeightPounds: $storedManualProfileWeightPounds,
                        bmrCalories: currentDailyCalorieModel.bmr,
                        burnedBaselineCaloriesToday: currentDailyCalorieModel.burnedBaseline,
                        burnedCaloriesToday: burnedCaloriesToday,
                        activeBurnedCaloriesToday: effectiveActivityCaloriesToday + exerciseCaloriesToday,
                        isUsingHealthDerivedBMR: currentDailyCalorieModel.usesBMR,
                        isUsingManualBodyProfile: isUsingManualBodyProfile,
                        isCalibrationEnabled: Binding(
                            get: { calibrationState.isEnabled },
                            set: { newValue in
                                calibrationState.isEnabled = newValue
                                saveCalibrationState()
                                syncCurrentDayGoalArchive()
                                if newValue {
                                    scheduleCalibrationEvaluation(force: true)
                                } else {
                                    scheduleCalibrationEvaluation(force: true)
                                }
                            }
                        ),
                        calibrationOffsetCalories: calibrationOffsetCalories,
                        calibrationStatusText: calibrationStatusText,
                        calibrationSkipReason: calibrationState.lastRunStatus == .skipped ? calibrationState.lastSkipReason : nil,
                        calibrationLastRunText: calibrationLastRunText,
                        calibrationNextRunText: calibrationNextRunText,
                        calibrationConfidenceText: calibrationConfidence.rawValue,
                        calibrationAppliedWeekCount: calibrationState.appliedWeekCount,
                        calibrationDataQualityPasses: calibrationState.dataQualityPasses,
                        calibrationDataQualityChecks: calibrationState.dataQualityChecks,
                        smartAdjustmentInsight: smartAdjustmentInsight,
                        tdeeAnalyticsInsight: tdeeAnalyticsInsight,
                        adaptiveTDEECalories: resolvedAdaptiveTDEECalories,
                        adaptiveCalorieTarget: adaptiveWeightGoalCalories,
                        adaptiveProgressText: adaptiveWeightGoalProgressText,
                        isCalorieBalancingEnabled: Binding(
                            get: { calorieBalanceState.isEnabled },
                            set: { newValue in
                                calorieBalanceState.isEnabled = newValue
                                saveCalorieBalanceState()
                                refreshTodayCalorieArchiveAfterBalanceChange()
                            }
                        ),
                        isCalorieBalancingForCut: goalTypeForDay(todayDayIdentifier) == .deficit,
                        calorieBalanceCountsOverGoal: calorieBalanceState.countsOverGoal,
                        calorieBalanceRemainingCalories: calorieBalanceState.remainingBalanceCalories,
                        calorieBalanceDailyAdjustmentCalories: calorieBalanceDailyAdjustmentCalories,
                        calorieBalanceEstimatedDays: calorieBalanceState.estimatedDaysRemaining,
                        calorieBalanceDroppedCalories: calorieBalanceState.droppedBalanceCalories,
                        onAdjustCalorieBalance: { magnitude in
                            adjustCalorieBalance(to: magnitude)
                        },
                        onResetCalorieBalance: {
                            resetCalorieBalance()
                        },
                        onRequestHealthAccess: {
                            Task {
                                await requestUnifiedHealthAccessAndRefresh()
                            }
                        }
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 4)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 110)
        }
    }

    var settingsTabView: some View {
        let activeThemeStyle = AppThemeStyle(rawValue: appThemeStyleRaw) ?? .ember
        return VStack(alignment: .leading, spacing: 0) {
            tabHeader(title: "Settings", subtitle: "App preferences that apply everywhere")
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 6)

            ScrollView {
                VStack(spacing: 14) {
                    Observing {
                        AppSettingsTabView(
                            trackedNutrientKeys: $trackedNutrientKeys,
                            availableNutrients: availableNutrients,
                            selectedAppIconChoiceRaw: $selectedAppIconChoiceRaw,
                            useAIBaseServings: $useAIBaseServings,
                            aiPortionMeasurementPreferenceRaw: $aiPortionMeasurementPreferenceRaw,
                            smartMealRemindersEnabled: $smartMealRemindersEnabled,
                            appThemeStyleRaw: $appThemeStyleRaw,
                            cloudSyncStatusTitle: cloudSyncStatus.title,
                            cloudSyncStatusDetail: cloudSyncStatus.detail,
                            cloudSyncStatusTint: cloudSyncStatusTint,
                            cloudSyncLastSuccessText: cloudSyncLastSuccessText,
                            isCloudSyncInFlight: cloudSyncStatus.isInFlight,
                            onRetryCloudSync: {
                                Task(priority: .utility) {
                                    await bootstrapCloudSync(trigger: .manual)
                                }
                            },
                            primaryHealthSourceStatusText: primaryHealthSourceStatusText,
                            isCurrentDevicePrimaryHealthSource: isCurrentDevicePrimaryHealthSource,
                            onMakePrimaryHealthSource: {
                                makeThisDevicePrimaryHealthSource()
                            }
                        )
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("App & Privacy")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(textPrimary)

                        VStack(spacing: 0) {
                            Button {
                                replaySetup()
                                Haptics.impact(.light)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "arrow.counterclockwise")
                                        .symbolRenderingMode(.monochrome)
                                        .foregroundStyle(textPrimary)
                                        .frame(width: 20)
                                    Text("Replay Onboarding")
                                        .foregroundStyle(textPrimary)
                                    Spacer()
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 16)
                            }
                            .buttonStyle(.plain)

                            Divider()
                                .overlay(Color.white.opacity(0.08))

                            Button {
                                exportUserData()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "square.and.arrow.up")
                                        .symbolRenderingMode(.monochrome)
                                        .foregroundStyle(textPrimary)
                                        .frame(width: 20)
                                    Text(isPreparingExport ? "Preparing…" : "Export Data")
                                        .foregroundStyle(textPrimary)
                                    Spacer()
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 16)
                            }
                            .buttonStyle(.plain)
                            .disabled(isPreparingExport)
                            .sheet(isPresented: $isShowingExportShareSheet, onDismiss: {
                                exportShareURL = nil
                            }) {
                                if let exportShareURL {
                                    ShareSheet(
                                        activityItems: [ExportFileActivityItemSource(fileURL: exportShareURL)],
                                        applicationActivities: [CopyExportFileActivity(fileURL: exportShareURL)],
                                        excludedActivityTypes: [.copyToPasteboard]
                                    )
                                } else {
                                    EmptyView()
                                }
                            }

                            Divider()
                                .overlay(Color.white.opacity(0.08))

                            Button {
                                isChoosingRestoreFile = true
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "square.and.arrow.down")
                                        .symbolRenderingMode(.monochrome)
                                        .foregroundStyle(textPrimary)
                                        .frame(width: 20)
                                    Text("Restore from Export")
                                        .foregroundStyle(textPrimary)
                                    Spacer()
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 16)
                            }
                            .buttonStyle(.plain)
                            .modifier(restorePrompts)

                            Divider()
                                .overlay(Color.white.opacity(0.08))

                            Button {
                                if let url = URL(string: "https://calorie-tracker-364e3.web.app/privacy") {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "doc.text")
                                        .symbolRenderingMode(.monochrome)
                                        .foregroundStyle(textPrimary)
                                        .frame(width: 20)
                                    Text("Privacy Policy")
                                        .foregroundStyle(textPrimary)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption.weight(.semibold))
                                        .symbolRenderingMode(.monochrome)
                                        .foregroundStyle(textSecondary)
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 16)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(AppTheme.cardSurface(for: activeThemeStyle))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(textSecondary.opacity(0.18), lineWidth: 1)
                            )
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 4)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 110)
        }
        .alert("Export Data", isPresented: Binding(
            get: { exportErrorMessage != nil },
            set: { if !$0 { exportErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportErrorMessage ?? "")
        }
    }

    struct UserDataExportPayloadV2: Codable {
        let schema: String
        let exportedAt: Date
        let app: AppInfo
        let settings: Settings
        let totals: Totals
        let days: [DaySummary]
        let meals: [MealLog]
        let exercises: [ExerciseLog]
        /// Every Apple Health workout since food logging began. Nil when Health couldn't be read.
        let healthWorkouts: [HealthWorkoutLog]?
        /// Each day's burned calories and goal under both smart adjustment methods, and which one was in use.
        let adjustmentMethods: AdjustmentLedger
        let weighIns: [WeighInLog]
        let quickAddFoods: [QuickAddFood]
        let recipes: [Recipe]
        let analysis: Analysis
        /// Everything exactly as saved. This is the part that can be restored.
        let backup: LogBackup

        struct AppInfo: Codable {
            let bundleID: String
            let version: String
            let build: String
        }

        struct Settings: Codable {
            let goalTypeRaw: String
            let deficitCalories: Int
            let useWeekendDeficit: Bool
            let weekendDeficitCalories: Int
            let surplusCalories: Int
            let fixedGoalCalories: Int
            let proteinGoal: Int
            let useAIBaseServings: Bool
            let aiPortionMeasurementPreferenceRaw: String
            let trackedNutrientKeys: [String]
            let nutrientGoals: [String: Int]
        }

        struct DaySummary: Codable {
            let dayIdentifier: String
            let caloriesConsumed: Int?
            let caloriesBurned: Int?
            let netCalories: Int?
            let calorieGoal: Int?
            let goalDeltaCalories: Int?
            let goalTypeRaw: String?
            let mealCount: Int?
            let exerciseCount: Int?
            let exerciseCalories: Int?
            let nutrientTotals: [String: Int]?
            let weighInPounds: Double?
            /// Smart adjustment included in `caloriesBurned`, on days it was saved.
            var smartAdjustmentCalories: Int? = nil
            var steps: Int? = nil
            var distanceMeters: Double? = nil
            /// Worked out again now from the day's steps and weight, before overlap with runs is removed.
            var stepCalories: Int? = nil
            /// Worked out again now from the day's weight and current age and height.
            var restingCalories: Int? = nil
            /// Health workouts that count toward calories burned.
            var healthWorkoutCalories: Int? = nil
        }

        struct MealLog: Codable {
            let dayIdentifier: String
            let createdAt: Date
            let mealGroup: String
            let name: String
            /// Total calories for this logged entry.
            let calories: Int
            /// Alias of `calories` kept for export compatibility.
            let totalCalories: Int
            /// All nutrients including protein (`g_protein`). Use `nutrientValues["g_protein"]` for protein.
            let nutrientValues: [String: Int]
            let loggedCount: Int
        }

        struct ExerciseLog: Codable {
            let dayIdentifier: String?
            let createdAt: Date
            let exerciseType: String
            let displayTitle: String
            let durationMinutes: Int
            let distanceMiles: Double?
            let calories: Int
        }

        struct HealthWorkoutLog: Codable {
            let dayIdentifier: String
            let startedAt: Date
            let activity: String
            let durationSeconds: Int
            let distanceMiles: Double?
            /// Calories the app gives this workout.
            let calories: Int
            /// Calories saved in Health with the workout.
            let healthCalories: Int?
            /// Walking calories inside a run, which the app takes back out of step calories.
            let overlappingStepCalories: Int
            /// False for walks, which count as steps, and for copies of another workout.
            let countsTowardBurned: Bool
        }

        struct WeighInLog: Codable {
            let dayIdentifier: String
            let representativePounds: Double
            let selectedSampleDate: Date
            let selectionMethod: String
            let sampleCount: Int
            let samples: [Sample]

            struct Sample: Codable {
                let timestamp: Date
                let pounds: Double
            }
        }

        struct Analysis: Codable {
            let calorieAccuracy: CalorieAccuracy
            let smartAdjustment: SmartAdjustment

            struct CalorieAccuracy: Codable {
                /// Mean absolute daily error from calibration, in calories.
                let meanAbsoluteDailyErrorCalories: Double?
                /// Root-mean-square daily error from calibration, in calories.
                let rmsDailyErrorCalories: Double?
                /// Most recent daily errors (as stored), newest last.
                let recentDailyErrorsCalories: [Double]
                /// Number of weekly calibration runs represented in the error arrays above (max 4).
                let dataWindowWeeks: Int
            }

            struct SmartAdjustment: Codable {
                let isEnabled: Bool
                /// Current calibration offset value (may differ from values used for past archived days).
                let calibrationOffsetCalories: Int
                /// True when any day has `smartAdjustmentCalories`; days before those were saved have none.
                let historicalCalibrationOffsetByDayAvailable: Bool
                let burnedBaselineReconstructionExact: Bool
                let appliedWeekCount: Int
                let lastAppliedWeekID: String?
                let lastRunDate: Date?
                let lastRunStatus: String
                let lastSkipReason: String?
                let dataQualityChecks: Int
                let dataQualityPasses: Int
                let dataQualityPassRate: Double?
                /// `caloriesBurned` in each DaySummary is the stored effective burned value used for that day.
                let burnedCaloriesIncludeOffset: Bool
            }
        }

        struct Totals: Codable {
            let daysWithMeals: Int
            let daysWithBurned: Int
            let totalMealsLogged: Int
            let totalExercisesLogged: Int
            let totalCaloriesConsumed: Int
            let totalCaloriesBurned: Int
            let totalNetCalories: Int
            let averageCaloriesConsumedPerMealDay: Double?
            let averageCaloriesBurnedPerBurnedDay: Double?
        }
    }

    struct ShareSheet: UIViewControllerRepresentable {
        let activityItems: [Any]
        var applicationActivities: [UIActivity]? = nil
        var excludedActivityTypes: [UIActivity.ActivityType]? = nil

        func makeUIViewController(context: Context) -> UIActivityViewController {
            let vc = UIActivityViewController(activityItems: activityItems, applicationActivities: applicationActivities)
            vc.excludedActivityTypes = excludedActivityTypes
            return vc
        }

        func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
    }

    final class ExportFileActivityItemSource: NSObject, UIActivityItemSource {
        private let fileURL: URL
        private let fileType: UTType

        init(fileURL: URL) {
            self.fileURL = fileURL
            fileType = fileURL.pathExtension == "csv" ? .commaSeparatedText : .json
        }

        func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
            fileURL
        }

        func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
            return fileURL
        }

        func activityViewController(_ activityViewController: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String {
            fileType.identifier
        }

        func activityViewController(_ activityViewController: UIActivityViewController, subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
            "Calorie Tracker Data Export"
        }
    }

    final class CopyExportFileActivity: UIActivity {
        private let fileURL: URL
        private let fileType: UTType

        init(fileURL: URL) {
            self.fileURL = fileURL
            fileType = fileURL.pathExtension == "csv" ? .commaSeparatedText : .json
            super.init()
        }

        override class var activityCategory: UIActivity.Category {
            .action
        }

        override var activityType: UIActivity.ActivityType? {
            UIActivity.ActivityType("com.calorietracker.copy-json-export")
        }

        override var activityTitle: String? {
            "Copy"
        }

        override var activityImage: UIImage? {
            UIImage(systemName: "doc.on.doc")
        }

        override func canPerform(withActivityItems activityItems: [Any]) -> Bool {
            true
        }

        override func perform() {
            guard let data = try? Data(contentsOf: fileURL) else {
                activityDidFinish(false)
                return
            }

            let provider = NSItemProvider()
            provider.suggestedName = fileURL.lastPathComponent
            provider.registerDataRepresentation(
                forTypeIdentifier: fileType.identifier,
                visibility: .all
            ) { completion in
                completion(data, nil)
                return nil
            }
            provider.registerDataRepresentation(
                forTypeIdentifier: UTType.data.identifier,
                visibility: .all
            ) { completion in
                completion(data, nil)
                return nil
            }
            provider.registerFileRepresentation(
                forTypeIdentifier: fileType.identifier,
                fileOptions: [],
                visibility: .all
            ) { completion in
                completion(self.fileURL, false, nil)
                return nil
            }
            UIPasteboard.general.setItemProviders([provider], localOnly: false, expirationDate: nil)
            activityDidFinish(true)
        }
    }

    func exportUserData(asSpreadsheet: Bool = false) {
        guard !isPreparingExport else { return }
        isPreparingExport = true
        exportErrorMessage = nil
        Task { @MainActor in
            defer { isPreparingExport = false }
            do {
                exportShareURL = asSpreadsheet ? try makeSpreadsheetFileURL() : try await makeUserDataExportFileURL()
                isShowingExportShareSheet = true
            } catch where HealthKitReader.isTemporarilyUnavailable(error) {
                exportErrorMessage = "Health can't be read while your phone is locked. Try again."
            } catch {
                exportErrorMessage = "The export couldn't be created. Try again."
            }
        }
    }

    /// Adds each day's activity from Health to `days`, and returns every workout in that time.
    /// Nil when Health can't be used on this device; throws if it's only locked.
    @MainActor
    private func addHealthActivity(
        to days: inout [UserDataExportPayloadV2.DaySummary]
    ) async throws -> [UserDataExportPayloadV2.HealthWorkoutLog]? {
        guard HKHealthStore.isHealthDataAvailable(),
              let firstDay = days.first(where: { $0.caloriesConsumed != nil })?.dayIdentifier,
              let start = CalorieModelEngine.interval(ofDay: firstDay)?.start else { return nil }
        let store = HKHealthStore()
        let interval = DateInterval(start: start, end: max(Date(), start))
        let steps: [String: Double]
        let distances: [String: Double]
        let workouts: [HKWorkout]
        do {
            steps = try await HealthKitReader.dailyTotals(for: .stepCount, unit: .count(), in: interval, store: store)
            distances = try await HealthKitReader.dailyTotals(
                for: .distanceWalkingRunning, unit: .meter(), in: interval, store: store
            )
            workouts = try await HealthKitReader.rawWorkouts(in: interval, store: store)
        } catch where !HealthKitReader.isTemporarilyUnavailable(error) {
            return nil
        }

        let workoutsByDay = Dictionary(grouping: workouts) { CalorieModelEngine.dayIdentifier(for: $0.startDate) }
        var logs: [UserDataExportPayloadV2.HealthWorkoutLog] = []
        // Each day uses the last weight known by then, as the app did at the time.
        var pounds = days.first(where: { $0.dayIdentifier >= firstDay && $0.weighInPounds != nil })?.weighInPounds
        for index in days.indices {
            let day = days[index].dayIdentifier
            pounds = days[index].weighInPounds ?? pounds
            guard day >= firstDay else { continue }
            var profile = resolvedBMRProfile
            if let pounds { profile?.weightPounds = Int(pounds.rounded()) }

            let dayWorkouts = workoutsByDay[day] ?? []
            let measured = try await HealthKitReader.exercises(from: dayWorkouts, profile: profile, store: store)
            let walking = Dictionary(measured.map { ($0.id, $0.reclassifiedWalkingCalories) }, uniquingKeysWith: { first, _ in first })
            let counted = healthWorkoutChanges.applied(to: measured)
            let countedIDs = Set(counted.map(\.id))
            for workout in dayWorkouts {
                let entry = HealthKitWorkoutMapper.makeExerciseEntry(from: workout, profile: profile)
                logs.append(.init(
                    dayIdentifier: day,
                    startedAt: workout.startDate,
                    activity: entry.displayTitle,
                    durationSeconds: Int(workout.duration.rounded()),
                    distanceMiles: entry.distanceMiles,
                    calories: healthWorkoutChanges.calories(for: entry.id) ?? entry.calories,
                    healthCalories: workout.totalEnergyBurned.map { Int($0.doubleValue(for: .kilocalorie()).rounded()) },
                    overlappingStepCalories: walking[entry.id] ?? entry.reclassifiedWalkingCalories,
                    countsTowardBurned: countedIDs.contains(entry.id)
                ))
            }

            days[index].healthWorkoutCalories = counted.reduce(0) { $0 + $1.calories }
            days[index].restingCalories = bmrSource == .manual
                ? manualBMRCalories
                : CalorieModelEngine.bmr(for: profile) ?? manualBMRCalories
            if let count = steps[day] {
                let meters = distances[day] ?? 0
                days[index].steps = Int(count.rounded())
                days[index].distanceMeters = meters.rounded()
                days[index].stepCalories = CalorieModelEngine.stepCalories(
                    steps: Int(count.rounded()), distanceMeters: meters, profile: profile
                )
            }
        }
        return logs.sorted { $0.startedAt > $1.startedAt }
    }

    @MainActor
    func makeUserDataExportFileURL() async throws -> URL {
        let bundle = Bundle.main
        let bundleID = bundle.bundleIdentifier ?? "unknown"
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"

        let snapshot = PersistentAppStateStore.shared.exportSnapshot(defaults: .standard)
        let decoded = Self.decodeSnapshotForAI(snapshot, hasDailyOffsets: !dailyCalibrationOffsetArchive.isEmpty)
        var days = decoded.days
        for index in days.indices {
            days[index].smartAdjustmentCalories = dailyCalibrationOffsetArchive[days[index].dayIdentifier]
        }
        let healthWorkouts = try await addHealthActivity(to: &days)

        let payload = UserDataExportPayloadV2(
            schema: "calorie-tracker-export/v6",
            exportedAt: Date(),
            app: .init(bundleID: bundleID, version: version, build: build),
            settings: decoded.settings,
            totals: decoded.totals,
            days: days,
            meals: decoded.meals,
            exercises: decoded.exercises,
            healthWorkouts: healthWorkouts,
            adjustmentMethods: adjustmentLedger,
            weighIns: decoded.weighIns,
            quickAddFoods: decoded.quickAddFoods,
            recipes: snapshot.flatMap { Self.decodeJSONString($0.recipesData) } ?? [],
            analysis: decoded.analysis,
            backup: LogBackup(defaults: .standard)
        )

        let encoder = JSONEncoder()
        // Keep export stable and human/AI-readable; also preserves struct ordering (analysis at bottom).
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)

        return try Self.saveExport(data, named: "calorie-tracker-export", type: "json", at: payload.exportedAt)
    }

    /// Every food logged, for Numbers or Excel. It can't be restored from.
    @MainActor
    private func makeSpreadsheetFileURL() throws -> URL {
        let log = PersistentAppStateStore.shared.exportSnapshot(defaults: .standard).map(Self.exportMealEntryArchive) ?? [:]
        let data = FoodSpreadsheet.data(log, tracked: activeNutrients.map(\.key))
        return try Self.saveExport(data, named: "calorie-tracker-foods", type: "csv", at: Date())
    }

    private static func saveExport(_ data: Data, named name: String, type: String, at date: Date) throws -> URL {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let filename = "\(name)-\(formatter.string(from: date).replacingOccurrences(of: ":", with: "-")).\(type)"
        let fm = FileManager.default
        let base = (try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let url = base.appendingPathComponent(filename)
        try data.write(to: url, options: [.atomic])
        return url
    }

    @MainActor
    static func decodeSnapshotForAI(
        _ snapshot: PersistentAppStateSnapshot?,
        hasDailyOffsets: Bool
    ) -> (
        settings: UserDataExportPayloadV2.Settings,
        totals: UserDataExportPayloadV2.Totals,
        days: [UserDataExportPayloadV2.DaySummary],
        meals: [UserDataExportPayloadV2.MealLog],
        exercises: [UserDataExportPayloadV2.ExerciseLog],
        weighIns: [UserDataExportPayloadV2.WeighInLog],
        quickAddFoods: [QuickAddFood],
        analysis: UserDataExportPayloadV2.Analysis
    ) {
        guard let snapshot else {
            return (
                settings: .init(
                    goalTypeRaw: "unknown",
                    deficitCalories: 0,
                    useWeekendDeficit: false,
                    weekendDeficitCalories: 0,
                    surplusCalories: 0,
                    fixedGoalCalories: 0,
                    proteinGoal: 0,
                    useAIBaseServings: false,
                    aiPortionMeasurementPreferenceRaw: AIPortionMeasurementPreference.preferWeight.rawValue,
                    trackedNutrientKeys: [],
                    nutrientGoals: [:]
                ),
                totals: .init(
                    daysWithMeals: 0,
                    daysWithBurned: 0,
                    totalMealsLogged: 0,
                    totalExercisesLogged: 0,
                    totalCaloriesConsumed: 0,
                    totalCaloriesBurned: 0,
                    totalNetCalories: 0,
                    averageCaloriesConsumedPerMealDay: nil,
                    averageCaloriesBurnedPerBurnedDay: nil
                ),
                days: [],
                meals: [],
                exercises: [],
                weighIns: [],
                quickAddFoods: [],
                analysis: .init(
                    calorieAccuracy: .init(
                        meanAbsoluteDailyErrorCalories: nil,
                        rmsDailyErrorCalories: nil,
                        recentDailyErrorsCalories: [],
                        dataWindowWeeks: 0
                    ),
                    smartAdjustment: .init(
                        isEnabled: false,
                        calibrationOffsetCalories: 0,
                        historicalCalibrationOffsetByDayAvailable: false,
                        burnedBaselineReconstructionExact: true,
                        appliedWeekCount: 0,
                        lastAppliedWeekID: nil,
                        lastRunDate: nil,
                        lastRunStatus: "unknown",
                        lastSkipReason: nil,
                        dataQualityChecks: 0,
                        dataQualityPasses: 0,
                        dataQualityPassRate: nil,
                        burnedCaloriesIncludeOffset: false
                    )
                )
            )
        }

        let dayEntries = exportMealEntryArchive(from: snapshot)
        let dayBurned: [String: Int] = decodeJSONString(snapshot.dailyBurnedCalorieArchiveData) ?? [:]
        let dayGoal: [String: Int] = decodeJSONString(snapshot.dailyCalorieGoalArchiveData) ?? [:]
        let dayGoalType: [String: String] = decodeJSONString(snapshot.dailyGoalTypeArchiveData) ?? [:]
        let dayExercises: [String: [ExerciseEntry]] = decodeJSONString(snapshot.dailyExerciseArchiveData) ?? [:]
        let trackedKeys: [String] = decodeJSONString(snapshot.trackedNutrientsData) ?? []
        let nutrientGoals: [String: Int] = decodeJSONString(snapshot.nutrientGoalsData) ?? [:]
        let quickAdds: [QuickAddFood] = decodeJSONString(snapshot.quickAddFoodsData) ?? []
        let weighIns: [HealthWeighInDay] = decodeJSONString(snapshot.healthWeighInsData) ?? []
        let calibration: CalibrationState = decodeJSONString(snapshot.calibrationStateData) ?? .default

        let settings = UserDataExportPayloadV2.Settings(
            goalTypeRaw: snapshot.goalTypeRaw,
            deficitCalories: snapshot.deficitCalories,
            useWeekendDeficit: snapshot.useWeekendDeficit,
            weekendDeficitCalories: snapshot.weekendDeficitCalories,
            surplusCalories: snapshot.surplusCalories,
            fixedGoalCalories: snapshot.fixedGoalCalories,
            proteinGoal: snapshot.proteinGoal,
            useAIBaseServings: snapshot.useAIBaseServings,
            aiPortionMeasurementPreferenceRaw: snapshot.aiPortionMeasurementPreferenceRaw,
            trackedNutrientKeys: trackedKeys,
            nutrientGoals: nutrientGoals
        )

        var meals: [UserDataExportPayloadV2.MealLog] = []
        meals.reserveCapacity(dayEntries.values.reduce(0) { $0 + $1.count })
        for (dayID, entries) in dayEntries {
            for e in entries {
                let count = max(1, e.loggedCount ?? 1)
                meals.append(.init(
                    dayIdentifier: dayID,
                    createdAt: e.createdAt,
                    mealGroup: e.mealGroup.rawValue,
                    name: e.name,
                    calories: e.calories,
                    totalCalories: e.calories,
                    nutrientValues: e.nutrientValues,
                    loggedCount: count
                ))
            }
        }
        meals.sort { $0.createdAt > $1.createdAt }

        var exercises: [UserDataExportPayloadV2.ExerciseLog] = []
        exercises.reserveCapacity(dayExercises.values.reduce(0) { $0 + $1.count })
        for (dayID, items) in dayExercises {
            for ex in items {
                exercises.append(.init(
                    dayIdentifier: dayID,
                    createdAt: ex.createdAt,
                    exerciseType: ex.exerciseType.rawValue,
                    displayTitle: ex.displayTitle,
                    durationMinutes: ex.durationMinutes,
                    distanceMiles: ex.distanceMiles,
                    calories: ex.calories
                ))
            }
        }
        exercises.sort { $0.createdAt > $1.createdAt }

        let weighInLogs: [UserDataExportPayloadV2.WeighInLog] = weighIns.map { day in
            .init(
                dayIdentifier: day.dayIdentifier,
                representativePounds: day.representativePounds,
                selectedSampleDate: day.selectedSampleDate,
                selectionMethod: day.selectionMethod.rawValue,
                sampleCount: day.sampleCount,
                samples: day.samples.map { .init(timestamp: $0.timestamp, pounds: $0.pounds) }
            )
        }.sorted { $0.selectedSampleDate > $1.selectedSampleDate }

        let weighInByDay = Dictionary(uniqueKeysWithValues: weighInLogs.map { ($0.dayIdentifier, $0.representativePounds) })

        let allDays = Set(dayEntries.keys)
            .union(dayBurned.keys)
            .union(dayGoal.keys)
            .union(dayGoalType.keys)
            .union(dayExercises.keys)
            .union(weighInByDay.keys)

        let days: [UserDataExportPayloadV2.DaySummary] = allDays.sorted().map { dayID in
            let entries = dayEntries[dayID] ?? []
            let consumed = entries.reduce(0) { partial, item in partial + item.calories }
            let hasConsumed = !entries.isEmpty
            let exerciseCount = dayExercises[dayID]?.count
            let exerciseCalories = dayExercises[dayID]?.reduce(0) { $0 + $1.calories }
            let nutrientTotals = entries.reduce(into: [String: Int]()) { partial, item in
                for (key, value) in item.nutrientValues {
                    partial[key, default: 0] += value
                }
            }
            let burned = dayBurned[dayID]
            let goal = dayGoal[dayID]
            let netCalories = (hasConsumed && burned != nil) ? (consumed - (burned ?? 0)) : nil
            let goalDeltaCalories = (hasConsumed && goal != nil) ? (consumed - (goal ?? 0)) : nil
            return .init(
                dayIdentifier: dayID,
                caloriesConsumed: hasConsumed ? consumed : nil,
                caloriesBurned: burned,
                netCalories: netCalories,
                calorieGoal: goal,
                goalDeltaCalories: goalDeltaCalories,
                goalTypeRaw: dayGoalType[dayID],
                mealCount: entries.isEmpty ? nil : entries.count,
                exerciseCount: (exerciseCount ?? 0) > 0 ? exerciseCount : nil,
                exerciseCalories: (exerciseCalories ?? 0) > 0 ? exerciseCalories : nil,
                nutrientTotals: nutrientTotals.isEmpty ? nil : nutrientTotals,
                weighInPounds: weighInByDay[dayID]
            )
        }

        let daysWithMeals = days.filter { $0.caloriesConsumed != nil }.count
        let daysWithBurned = days.filter { $0.caloriesBurned != nil }.count
        let totalCaloriesConsumed = days.compactMap(\.caloriesConsumed).reduce(0, +)
        let totalCaloriesBurned = days.compactMap(\.caloriesBurned).reduce(0, +)
        let totals = UserDataExportPayloadV2.Totals(
            daysWithMeals: daysWithMeals,
            daysWithBurned: daysWithBurned,
            totalMealsLogged: meals.count,
            totalExercisesLogged: exercises.count,
            totalCaloriesConsumed: totalCaloriesConsumed,
            totalCaloriesBurned: totalCaloriesBurned,
            totalNetCalories: totalCaloriesConsumed - totalCaloriesBurned,
            averageCaloriesConsumedPerMealDay: daysWithMeals > 0 ? (Double(totalCaloriesConsumed) / Double(daysWithMeals)) : nil,
            averageCaloriesBurnedPerBurnedDay: daysWithBurned > 0 ? (Double(totalCaloriesBurned) / Double(daysWithBurned)) : nil
        )

        let recentErrors = calibration.recentDailyErrors
        let absErrors = recentErrors.map { abs($0) }
        let meanAbs = absErrors.isEmpty ? nil : (absErrors.reduce(0, +) / Double(absErrors.count))
        let rms: Double? = {
            guard !recentErrors.isEmpty else { return nil }
            let meanSq = recentErrors.map { $0 * $0 }.reduce(0, +) / Double(recentErrors.count)
            return sqrt(meanSq)
        }()
        let passRate: Double? = {
            guard calibration.dataQualityChecks > 0 else { return nil }
            return Double(calibration.dataQualityPasses) / Double(calibration.dataQualityChecks)
        }()

        let analysis = UserDataExportPayloadV2.Analysis(
            calorieAccuracy: .init(
                meanAbsoluteDailyErrorCalories: meanAbs,
                rmsDailyErrorCalories: rms,
                recentDailyErrorsCalories: recentErrors,
                dataWindowWeeks: recentErrors.count
            ),
            smartAdjustment: .init(
                isEnabled: calibration.isEnabled,
                calibrationOffsetCalories: calibration.calibrationOffsetCalories,
                historicalCalibrationOffsetByDayAvailable: hasDailyOffsets,
                burnedBaselineReconstructionExact: calibration.appliedWeekCount == 0,
                appliedWeekCount: calibration.appliedWeekCount,
                lastAppliedWeekID: calibration.lastAppliedWeekID,
                lastRunDate: calibration.lastRunDate,
                lastRunStatus: calibration.lastRunStatus.rawValue,
                lastSkipReason: calibration.lastSkipReason,
                dataQualityChecks: calibration.dataQualityChecks,
                dataQualityPasses: calibration.dataQualityPasses,
                dataQualityPassRate: passRate,
                burnedCaloriesIncludeOffset: true
            )
        )

        return (
            settings: settings,
            totals: totals,
            days: days,
            meals: meals,
            exercises: exercises,
            weighIns: weighInLogs,
            quickAddFoods: quickAdds,
            analysis: analysis
        )
    }

    static func decodeJSONString<T: Decodable>(_ jsonString: String) -> T? {
        guard !jsonString.isEmpty, let data = jsonString.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func exportMealEntryArchive(from snapshot: PersistentAppStateSnapshot) -> [String: [MealEntry]] {
        var dayEntries: [String: [MealEntry]] = decodeJSONString(snapshot.dailyEntryArchiveData) ?? [:]
        guard let legacyEntries: [MealEntry] = decodeJSONString(snapshot.mealEntriesData), !legacyEntries.isEmpty else {
            return dayEntries
        }

        var knownEntryIDs = Set(dayEntries.values.flatMap { $0.map(\.id) })
        for entry in legacyEntries where !knownEntryIDs.contains(entry.id) {
            let dayIdentifier = launchDayIdentifier(for: entry.createdAt)
            dayEntries[dayIdentifier, default: []].append(entry)
            knownEntryIDs.insert(entry.id)
        }

        return dayEntries.mapValues { entries in
            entries.sorted { $0.createdAt < $1.createdAt }
        }
    }


}
