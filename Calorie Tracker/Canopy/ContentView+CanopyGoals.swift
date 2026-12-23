import SwiftUI

extension ContentView {

    // MARK: - Goals

    var canopyGoals: some View {
        CanopyScreen(
            title: "Goals",
            collapsedSubtitle: displayedCalorieGoal.map { "\($0.formatted()) calories a day" }
        ) {
            VStack(spacing: 10) {
                Text(displayedCalorieGoal?.formatted() ?? "--")
                    .font(.system(size: 54, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: Double(calorieGoal)))
                Text("calories today")
                    .foregroundStyle(Canopy.headSecondary)
                Text(canopyGoalExplanation)
                    .font(.footnote)
                    .foregroundStyle(Canopy.headSecondary)
                    .multilineTextAlignment(.center)
            }
            .animation(.snappy, value: calorieGoal)
        } rows: {
            canopyPlan
            canopyNutrientGoals
            canopyBody
            if caloriePlanningMode == .calorieBased, goalType != .fixed { canopySmartAdjustment }
            if caloriePlanningMode == .weightGoal || goalType != .fixed { canopyBalancing }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    canopySettings
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .sheet(isPresented: $canopy.isAdjustingBalance) {
            CanopySheet {
                CanopyBalanceView(
                    balance: calorieBalanceState.remainingBalanceCalories,
                    isBalancingEnabled: calorieBalanceState.isEnabled,
                    onSave: { adjustCalorieBalance(to: $0) }
                )
            }
        }
        .sheet(isPresented: $canopy.isShowingAdjustmentInfo) { canopyAdjustmentInfo }
    }

    // MARK: - Header

    private var canopyGoalExplanation: String {
        switch caloriePlanningMode {
        case .weightGoal:
            let change = canopyWeeklyChange.wrappedValue
            guard abs(change) > 0.001 else { return "Holding your weight steady" }
            return "To \(change < 0 ? "lose" : "gain") \(abs(change).formatted(.number.precision(.fractionLength(0...2)))) lb a week"
        case .calorieBased:
            let amount = deficitForDay(todayDayIdentifier)
            switch goalType {
            case .fixed: return "The same every day"
            case .deficit: return "\(amount.formatted()) below what you burn"
            case .surplus: return "\(amount.formatted()) above what you burn"
            }
        }
    }

    private var canopyWeightGoal: Binding<WeightGoalState> {
        Binding(
            get: { weightGoalState },
            set: { newValue in
                weightGoalState = newValue
                saveWeightGoalState()
                scheduleAdaptiveWeightGoalEvaluation(force: true)
                if caloriePlanningMode == .weightGoal { syncCurrentDayGoalArchive() }
            }
        )
    }

    private var canopyWeeklyChange: Binding<Double> {
        let reference = max(
            weightGoalState.trendWeightPounds
                ?? effectiveHealthProfile.map { Double($0.weightPounds) }
                ?? (storedManualProfileWeightPounds > 0 ? Double(storedManualProfileWeightPounds) : nil)
                ?? weightGoalState.targetWeightPounds
                ?? 170,
            1
        )
        return Binding(
            get: {
                let pounds = weightGoalState.weeklyChangePounds ?? weightGoalState.weeklyRateFraction * reference
                return abs(pounds) < 0.005 ? 0 : pounds
            },
            set: { pounds in
                let limit = AdaptiveWeightGoalEngine.maximumWeeklyChangePounds
                let bounded = min(max(pounds, -limit), limit)
                var state = weightGoalState
                state.weeklyChangePounds = bounded
                state.weeklyRateFraction = bounded / reference
                canopyWeightGoal.wrappedValue = state
            }
        )
    }

    // MARK: - Plan

    @ViewBuilder
    private var canopyPlan: some View {
        CanopySectionTitle(title: "Plan")
        Picker("Based on", selection: $caloriePlanningModeRaw) {
            Text("Weight goal").tag(CaloriePlanningMode.weightGoal.rawValue)
            Text("Calories burned").tag(CaloriePlanningMode.calorieBased.rawValue)
        }
        .pickerStyle(.menu)
        switch caloriePlanningMode {
        case .weightGoal: canopyWeightPlan
        case .calorieBased: canopyCaloriePlan
        }
    }

    @ViewBuilder
    private var canopyWeightPlan: some View {
        LabeledContent {
            HStack(spacing: 8) {
                TextField("0", value: canopyWeeklyChange, format: .number.precision(.fractionLength(0...2)).sign(strategy: .always(includingZero: false)))
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .foregroundStyle(Canopy.ink)
                    .accessibilityLabel("Weekly change in pounds")
                Text("lb")
                Stepper("Weekly change", value: canopyWeeklyChange, in: -2...2, step: 0.25).labelsHidden()
                    .sensoryFeedback(.selection, trigger: canopyWeeklyChange.wrappedValue)
            }
        } label: {
            Text("Weekly change")
        }
        if weightGoalState.estimateConfidence == .starting {
            Picker("Activity level", selection: canopyWeightGoal.activityLevel) {
                ForEach(TDEEActivityLevel.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
        }
        LabeledContent("Calories you burn", value: "\(resolvedAdaptiveTDEECalories.formatted()) a day")
        LabeledContent("Daily target", value: "\(adaptiveWeightGoalCalories.formatted()) cal")
        LabeledContent("Confidence", value: weightGoalState.estimateConfidence.rawValue)
        canopyNote("\(adaptiveWeightGoalProgressText) Log all your food and weigh in three or four times a week for the best estimate.")
    }

    @ViewBuilder
    private var canopyCaloriePlan: some View {
        Picker("Goal", selection: $goalTypeRaw) {
            ForEach(GoalType.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
        }
        .pickerStyle(.segmented)
        .sensoryFeedback(.selection, trigger: goalTypeRaw)
        switch goalType {
        case .deficit:
            CanopyStepperRow(title: "Eat below burned by", unit: "cal", value: $storedDeficitCalories, range: 0...2500, step: 50)
        case .surplus:
            CanopyStepperRow(title: "Eat above burned by", unit: "cal", value: $storedSurplusCalories, range: 0...2500, step: 50)
        case .fixed:
            CanopyStepperRow(title: "Calories each day", unit: "cal", value: $storedFixedGoalCalories, range: 1...6000, step: 50)
        }
        if goalType != .fixed {
            Toggle("Different goal on weekends", isOn: $useWeekendDeficit)
            if useWeekendDeficit {
                CanopyStepperRow(
                    title: goalType == .surplus ? "Weekend surplus" : "Weekend deficit",
                    unit: "cal",
                    value: $storedWeekendDeficitCalories,
                    range: 0...2500,
                    step: 50
                )
            }
        }
    }

    private func canopyNote(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Canopy.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .listRowSeparator(.hidden)
    }

    // MARK: - Nutrients

    @ViewBuilder
    private var canopyNutrientGoals: some View {
        CanopySectionTitle(title: "Nutrients")
        ForEach(trackedNutrientKeys, id: \.self) { key in
            let nutrient = NutrientCatalog.definition(for: key)
            CanopyStepperRow(
                title: nutrient.name,
                unit: nutrient.unit,
                value: Binding(
                    get: { nutrientGoals[key] ?? nutrient.defaultGoal },
                    set: { nutrientGoals[key] = min(max($0, nutrient.minGoal), nutrient.maxGoal) }
                ),
                range: nutrient.minGoal...nutrient.maxGoal,
                step: nutrient.step
            )
        }
        NavigationLink("Choose nutrients") { canopyNutrientPicker }
    }

    var canopyNutrientPicker: some View {
        List(availableNutrients) { nutrient in
            let isTracked = trackedNutrientKeys.contains(nutrient.key)
            Button {
                if isTracked {
                    trackedNutrientKeys.removeAll { $0 == nutrient.key }
                } else {
                    trackedNutrientKeys.append(nutrient.key)
                }
                Haptics.selection()
            } label: {
                HStack {
                    Text(nutrient.name).foregroundStyle(.primary)
                    Text(nutrient.unit).foregroundStyle(.secondary)
                    Spacer()
                    if isTracked { Image(systemName: "checkmark").fontWeight(.semibold) }
                }
                .contentShape(.rect)
            }
            .accessibilityAddTraits(isTracked ? .isSelected : [])
        }
        .navigationTitle("Nutrients")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Body

    @ViewBuilder
    private var canopyBody: some View {
        CanopySectionTitle(title: "Calories you burn")
        HStack(alignment: .top) {
            canopyFigure("At rest", currentDailyCalorieModel.bmr?.formatted() ?? "--")
            canopyFigure("Activity", (effectiveActivityCaloriesToday + exerciseCaloriesToday).formatted())
            canopyFigure("Today", burnedCaloriesToday.formatted())
        }
        NavigationLink {
            canopyBodyProfile
        } label: {
            LabeledContent("Body profile", value: bmrSource.title)
        }
    }

    private var canopyBodyProfile: some View {
        Form {
            Section {
                Picker("Source", selection: Binding(
                    get: { bmrSourceRaw },
                    set: { newValue in
                        if newValue == BMRSource.bodyDetails.rawValue, storedManualProfileAge == 0 { fillCanopyBodyDetails() }
                        bmrSourceRaw = newValue
                    }
                )) {
                    ForEach(BMRSource.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Where body details come from")
            } footer: {
                if isUsingSyncedHealthFallback { Text("Synced from your iPhone.") }
            }
            switch bmrSource {
            case .automatic:
                Section {
                    if let profile = effectiveHealthProfile {
                        LabeledContent("Age", value: "\(profile.bmrProfile.age)")
                        LabeledContent("Sex", value: profile.bmrProfile.sex.title)
                        LabeledContent("Height", value: profile.heightDisplay)
                        LabeledContent("Weight", value: profile.weightDisplay)
                        Button("Edit these details") {
                            fillCanopyBodyDetails()
                            bmrSourceRaw = BMRSource.bodyDetails.rawValue
                        }
                    } else {
                        Text("Apple Health doesn't have a complete profile. Allow access, or enter your details instead.")
                            .foregroundStyle(.secondary)
                    }
                    if healthKitService.authorizationState != .connected || effectiveHealthProfile == nil {
                        Button(healthKitService.authorizationState == .connected ? "Refresh Apple Health" : "Connect Apple Health", systemImage: "heart") {
                            Task { await requestUnifiedHealthAccessAndRefresh() }
                        }
                    }
                }
            case .bodyDetails:
                Section {
                    canopyDetailField("Age", "years", $storedManualProfileAge)
                    Picker("Sex", selection: $storedManualProfileSexRaw) {
                        ForEach(BMRSex.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    canopyDetailField("Height, feet", "ft", $storedManualProfileHeightFeet)
                    canopyDetailField("Height, inches", "in", $storedManualProfileHeightInches)
                    canopyDetailField("Weight", "lb", $storedManualProfileWeightPounds)
                } footer: {
                    Text(canopyBodyDetailsProblem ?? "Used to work out the calories you burn at rest.")
                        .foregroundStyle(canopyBodyDetailsProblem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                }
            case .manual:
                Section {
                    CanopyStepperRow(title: "Burned at rest", unit: "cal", value: $storedManualBMRCalories, range: 800...4000, step: 50)
                } footer: {
                    Text("Use this if you know your measured BMR.")
                }
            }
        }
        .navigationTitle("Body profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
    }

    private func canopyDetailField(_ title: String, _ unit: String, _ value: Binding<Int>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField("0", value: value, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.primary)
                    .accessibilityLabel(title)
                Text(unit)
            }
        }
    }

    private var canopyBodyDetailsProblem: String? {
        if !(13...100).contains(storedManualProfileAge) { return "Enter an age from 13 to 100." }
        if !(3...8).contains(storedManualProfileHeightFeet) || !(0...11).contains(storedManualProfileHeightInches) {
            return "Enter a height from 3 ft to 8 ft 11 in."
        }
        if !(60...700).contains(storedManualProfileWeightPounds) { return "Enter a weight from 60 to 700 lb." }
        return nil
    }

    private func fillCanopyBodyDetails() {
        guard let profile = effectiveHealthProfile?.bmrProfile else { return }
        storedManualProfileAge = profile.age
        storedManualProfileHeightFeet = profile.heightFeet
        storedManualProfileHeightInches = profile.heightInches
        storedManualProfileWeightPounds = profile.weightPounds
        storedManualProfileSexRaw = profile.sex.rawValue
    }

    // MARK: - Corrections

    @ViewBuilder
    private var canopySmartAdjustment: some View {
        CanopySectionTitle(title: "Corrections")
        Toggle(isOn: Binding(
            get: { calibrationState.isEnabled },
            set: { newValue in
                calibrationState.isEnabled = newValue
                saveCalibrationState()
                syncCurrentDayGoalArchive()
                scheduleCalibrationEvaluation(force: true)
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Smart adjustment")
                Text(canopyAdjustmentText)
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
            }
        }
        Button { canopy.isShowingAdjustmentInfo = true } label: {
            HStack {
                Text("How it's calculated").foregroundStyle(Canopy.ink)
                Spacer()
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .canopyTap(.plain)
    }

    private var canopyAdjustmentText: String {
        guard calibrationState.isEnabled else { return "Corrects burned calories using your weekly weigh-ins." }
        if calibrationState.lastRunStatus == .skipped, let reason = calibrationState.lastSkipReason, !reason.isEmpty {
            return "Waiting: \(reason)"
        }
        guard calibrationStatusText.localizedCaseInsensitiveContains("applied") else { return "No adjustment applied yet." }
        return calibrationOffsetCalories == 0
            ? "No adjustment needed this week."
            : "\(String(format: "%+d", calibrationOffsetCalories)) cal a day this week."
    }

    private var canopyAdjustmentInfo: some View {
        SmartAdjustmentInfoView(
            isCalibrationEnabled: calibrationState.isEnabled,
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
            healthAuthorizationState: healthKitService.authorizationState,
            healthProfile: effectiveHealthProfile,
            isUsingSyncedHealthFallback: isUsingSyncedHealthFallback,
            syncedHealthSourceLabel: syncedHealthSourceDeviceType == .iphone ? "iPhone" : nil,
            bmrCalories: currentDailyCalorieModel.bmr,
            burnedBaselineCaloriesToday: currentDailyCalorieModel.burnedBaseline,
            burnedCaloriesToday: burnedCaloriesToday,
            activeBurnedCaloriesToday: effectiveActivityCaloriesToday + exerciseCaloriesToday,
            isUsingHealthDerivedBMR: currentDailyCalorieModel.usesBMR
        )
    }

    // MARK: - Balancing

    @ViewBuilder
    private var canopyBalancing: some View {
        let balance = calorieBalanceState.remainingBalanceCalories
        let dropped = calorieBalanceState.droppedBalanceCalories
        CanopySectionTitle(title: "Balance")
        Toggle(isOn: Binding(
            get: { calorieBalanceState.isEnabled },
            set: { newValue in
                calorieBalanceState.isEnabled = newValue
                saveCalorieBalanceState()
                refreshTodayCalorieArchiveAfterBalanceChange()
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Balance out over days")
                Text(canopyBalanceText)
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
            }
        }
        if dropped != 0 {
            canopyNote("\(abs(dropped).formatted()) cal dropped above the \(CalorieBalanceState.maximumBalance.formatted()) cal limit.")
        }
        if balance != 0 {
            Button("Adjust balance") { Haptics.impact(.light); canopy.isAdjustingBalance = true }
        }
        if calorieBalanceState.isEnabled || balance != 0 || dropped != 0 {
            Button("Reset balance", role: .destructive) { canopy.isConfirmingBalanceReset = true }
                .confirmationDialog("Reset balance?", isPresented: $canopy.isConfirmingBalanceReset, titleVisibility: .visible) {
                    Button("Reset balance", role: .destructive) { resetCalorieBalance() }
                } message: {
                    Text("This clears your saved calorie balance.")
                }
        }
    }

    private var canopyBalanceText: String {
        let balance = calorieBalanceState.remainingBalanceCalories
        let isCut = goalTypeForDay(todayDayIdentifier) == .deficit
        guard calorieBalanceState.isEnabled else {
            if balance != 0 { return "\(abs(balance).formatted()) saved calories are ready to spread out." }
            return isCut
                ? "Spreads calories you eat above what you burn over the next days."
                : "Spreads days over or under your goal over the next days."
        }
        guard balance != 0 else {
            return isCut ? "Nothing to balance. Only calories above what you burn count." : "Nothing to balance."
        }
        let days = calorieBalanceState.estimatedDaysRemaining
        guard days > 0 else { return "\(abs(balance).formatted()) cal tracked, too small to change your goal." }
        let daily = calorieBalanceDailyAdjustmentCalories
        return "\(daily > 0 ? "Subtracting" : "Adding") \(abs(daily)) cal a day for about \(days) \(days == 1 ? "day" : "days")."
    }
}

/// A number you can type or step.
struct CanopyStepperRow: View {
    let title: String
    let unit: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                TextField("0", value: Binding(
                    get: { value },
                    set: { value = min(max($0, range.lowerBound), range.upperBound) }
                ), format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .foregroundStyle(Canopy.ink)
                .frame(maxWidth: 70)
                .accessibilityLabel(title)
                Text(unit)
                Stepper(title, value: $value, in: range, step: step).labelsHidden()
                    .sensoryFeedback(.selection, trigger: value)
            }
        } label: {
            Text(title).foregroundStyle(Canopy.ink)
        }
    }
}
