import SwiftUI

struct SmartAdjustmentInsight {
    let freshTDEECalories: Int?
    let projectedOffsetCalories: Int?
    let projectedOffsetStepCalories: Int?
    let projectedTDEECalories: Int?
    let averageIntakeCalories: Int?
    let averageBaseBurnCalories: Int?
    let predictedWeightChangePounds: Double?
    let actualWeightChangePounds: Double?
    let priorAverageWeightPounds: Double?
    let currentAverageWeightPounds: Double?
    let dailyErrorCalories: Int?
    let intakeLoggedDays: Int
    let priorWeighInCount: Int
    let currentWeighInCount: Int
    let missingBurnDays: Int
    let isProjectedAtLimit: Bool
    let unavailableReason: String?

    static let unavailable = SmartAdjustmentInsight(
        freshTDEECalories: nil,
        projectedOffsetCalories: nil,
        projectedOffsetStepCalories: nil,
        projectedTDEECalories: nil,
        averageIntakeCalories: nil,
        averageBaseBurnCalories: nil,
        predictedWeightChangePounds: nil,
        actualWeightChangePounds: nil,
        priorAverageWeightPounds: nil,
        currentAverageWeightPounds: nil,
        dailyErrorCalories: nil,
        intakeLoggedDays: 0,
        priorWeighInCount: 0,
        currentWeighInCount: 0,
        missingBurnDays: 0,
        isProjectedAtLimit: false,
        unavailableReason: "Not enough recent Health weight, eating, and burn data yet."
    )
}

struct TDEEAnalyticsInsight {
    struct EnergyComponent: Identifiable {
        let id: String
        let title: String
        let calories: Int
        let color: Color
    }

    let tdeeCalories: Int?
    let averageIntakeCalories: Int?
    let averageBMRCalories: Int?
    let averageRecordedBurnCalories: Int?
    let averageActiveCalories: Int?
    let thermicEffectCalories: Int?
    let neatCalories: Int?
    let weightChangePounds: Double?
    let dailyWeightEnergyCalories: Int?
    let loggedIntakeDays: Int
    let loggedBurnDays: Int
    let weighInCount: Int
    let windowDayCount: Int
    let unavailableReason: String?

    var isAvailable: Bool { tdeeCalories != nil && unavailableReason == nil }

    var energyComponents: [EnergyComponent] {
        [
            EnergyComponent(id: "bmr", title: "BMR", calories: averageBMRCalories ?? 0, color: AppTheme.info),
            EnergyComponent(id: "active", title: "Active", calories: averageActiveCalories ?? 0, color: AppTheme.accent),
            EnergyComponent(id: "neat", title: "NEAT", calories: neatCalories ?? 0, color: Color(red: 0.42, green: 0.79, blue: 0.58)),
            EnergyComponent(id: "tef", title: "TEF", calories: thermicEffectCalories ?? 0, color: Color(red: 0.96, green: 0.66, blue: 0.35))
        ]
    }

    static let unavailable = TDEEAnalyticsInsight(
        tdeeCalories: nil,
        averageIntakeCalories: nil,
        averageBMRCalories: nil,
        averageRecordedBurnCalories: nil,
        averageActiveCalories: nil,
        thermicEffectCalories: nil,
        neatCalories: nil,
        weightChangePounds: nil,
        dailyWeightEnergyCalories: nil,
        loggedIntakeDays: 0,
        loggedBurnDays: 0,
        weighInCount: 0,
        windowDayCount: 30,
        unavailableReason: "Need more completed-day intake, burn, and weight data."
    )
}

struct ProfileGoalsView: View {
    @Binding var caloriePlanningModeRaw: String
    @Binding var weightGoalState: WeightGoalState
    @Binding var deficitCalories: Int
    @Binding var goalTypeRaw: String
    @Binding var surplusCalories: Int
    @Binding var fixedGoalCalories: Int
    @Binding var useWeekendDeficit: Bool
    @Binding var weekendDeficitCalories: Int
    let trackedNutrientKeys: [String]
    @Binding var nutrientGoals: [String: Int]
    let healthAuthorizationState: HealthKitService.AuthorizationState
    let healthProfile: HealthKitService.SyncedProfile?
    let isUsingSyncedHealthFallback: Bool
    let syncedHealthSourceLabel: String?
    @Binding var bmrSourceRaw: String
    @Binding var manualBMRCalories: Int
    @Binding var manualProfileAge: Int
    @Binding var manualProfileSexRaw: String
    @Binding var manualProfileHeightFeet: Int
    @Binding var manualProfileHeightInches: Int
    @Binding var manualProfileWeightPounds: Int
    let bmrCalories: Int?
    let burnedBaselineCaloriesToday: Int
    let burnedCaloriesToday: Int
    let activeBurnedCaloriesToday: Int
    let isUsingHealthDerivedBMR: Bool
    let isUsingManualBodyProfile: Bool
    @Binding var isCalibrationEnabled: Bool
    let calibrationOffsetCalories: Int
    let calibrationStatusText: String
    let calibrationSkipReason: String?
    let calibrationLastRunText: String
    let calibrationNextRunText: String
    let calibrationConfidenceText: String
    let calibrationAppliedWeekCount: Int
    let calibrationDataQualityPasses: Int
    let calibrationDataQualityChecks: Int
    let smartAdjustmentInsight: SmartAdjustmentInsight
    let tdeeAnalyticsInsight: TDEEAnalyticsInsight
    let adaptiveTDEECalories: Int
    let adaptiveCalorieTarget: Int
    let adaptiveProgressText: String
    @Binding var isCalorieBalancingEnabled: Bool
    let isCalorieBalancingForCut: Bool
    let calorieBalanceCountsOverGoal: Bool
    let calorieBalanceRemainingCalories: Int
    let calorieBalanceDailyAdjustmentCalories: Int
    let calorieBalanceEstimatedDays: Int
    let calorieBalanceDroppedCalories: Int
    let onAdjustCalorieBalance: (Int) -> Void
    let onResetCalorieBalance: () -> Void
    let onRequestHealthAccess: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appThemeStyle") private var appThemeStyleRaw: String = AppThemeStyle.ember.rawValue
    @State private var isShowingSmartAdjustmentInfo = false
    @State private var isShowingCalorieBalanceResetConfirmation = false
    @State private var isShowingCalorieBalanceAdjustment = false
    @State private var isShowingEnergyProfileEditor = false
    @State private var selectedEnergyProfileField: EnergyProfileField?
    @State private var weeklyRateText = ""
    @FocusState private var isWeeklyRateFocused: Bool

    private enum EnergyProfileField: String, Identifiable {
        case age
        case sex
        case height
        case weight

        var id: String { rawValue }

        var title: String {
            switch self {
            case .age: return "Age"
            case .sex: return "Sex"
            case .height: return "Height"
            case .weight: return "Weight"
            }
        }
    }

    private var isBlueprint: Bool { appThemeStyleRaw == AppThemeStyle.blueprint.rawValue }
    private var themeStyle: AppThemeStyle { AppThemeStyle(rawValue: appThemeStyleRaw) ?? .ember }

    private var cardSurface: Color {
        AppTheme.cardSurface(for: themeStyle)
    }

    private var controlSurface: Color {
        profileSurfaceSecondary
    }

    private var profileSurfacePrimary: Color {
        colorScheme == .dark
            ? AppTheme.surfaceBase(for: themeStyle)
            : Color.white
    }

    private var profileSurfaceSecondary: Color {
        colorScheme == .dark
            ? AppTheme.inputSurface(for: themeStyle)
            : (isBlueprint ? Color(red: 0.96, green: 0.97, blue: 0.99) : Color(red: 0.97, green: 0.96, blue: 0.94))
    }

    private var profileTextPrimary: Color {
        colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.95, green: 0.96, blue: 0.98) : Color(red: 0.961, green: 0.941, blue: 0.902))
            : (isBlueprint ? Color(red: 0.10, green: 0.11, blue: 0.14) : Color(red: 0.12, green: 0.10, blue: 0.08))
    }

    private var profileTextSecondary: Color {
        colorScheme == .dark
            ? AppTheme.secondaryText
            : (isBlueprint ? Color(red: 0.45, green: 0.47, blue: 0.52) : Color(red: 0.45, green: 0.42, blue: 0.38))
    }

    private var titleColor: Color {
        profileTextPrimary
    }

    private var secondaryTextColor: Color {
        profileTextSecondary
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(cardSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(secondaryTextColor.opacity(0.18), lineWidth: 1)
            )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionCard(title: "Calorie Planning Mode") {
                planningModeSection
            }

            if caloriePlanningModeRaw == CaloriePlanningMode.weightGoal.rawValue {
                sectionCard(title: "Weight Goal") {
                    weightGoalSection
                }
            } else {
                sectionCard(title: "Calorie Goals") {
                    calorieGoalsSection
                }
            }

            sectionCard(title: "Nutrient Goals") {
                nutrientGoalsSection
            }

            sectionCard(title: "Body Profile") {
                bodyProfileSection
            }

            if caloriePlanningModeRaw == CaloriePlanningMode.calorieBased.rawValue, goalTypeRaw != "fixed" {
                if isCalibrationEnabled {
                    sectionCard(
                        title: "Smart Adjustment",
                        trailing: {
                            smartAdjustmentHeaderControls
                        }
                    ) {
                        smartAdjustmentSection
                    }
                } else {
                    sectionCard(
                        title: "Smart Adjustment",
                        trailing: {
                            smartAdjustmentHeaderControls
                        }
                    ) {
                        Text("Auto-adjusts burned calories from your weekly Health weigh-ins.")
                            .font(.subheadline)
                            .foregroundStyle(secondaryTextColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

            }

            if caloriePlanningModeRaw == CaloriePlanningMode.weightGoal.rawValue || goalTypeRaw != "fixed" {
                sectionCard(
                    title: "Calorie Balancing",
                    trailing: {
                        Toggle("", isOn: $isCalorieBalancingEnabled)
                            .labelsHidden()
                            .accessibilityLabel("Enable calorie balancing")
                    }
                ) {
                    calorieBalancingSection
                }
            }
        }
        .sheet(isPresented: $isShowingSmartAdjustmentInfo) {
            SmartAdjustmentInfoView(
                isCalibrationEnabled: isCalibrationEnabled,
                calibrationOffsetCalories: calibrationOffsetCalories,
                calibrationStatusText: calibrationStatusText,
                calibrationSkipReason: calibrationSkipReason,
                calibrationLastRunText: calibrationLastRunText,
                calibrationNextRunText: calibrationNextRunText,
                calibrationConfidenceText: calibrationConfidenceText,
                calibrationAppliedWeekCount: calibrationAppliedWeekCount,
                calibrationDataQualityPasses: calibrationDataQualityPasses,
                calibrationDataQualityChecks: calibrationDataQualityChecks,
                smartAdjustmentInsight: smartAdjustmentInsight,
                tdeeAnalyticsInsight: tdeeAnalyticsInsight,
                healthAuthorizationState: healthAuthorizationState,
                healthProfile: healthProfile,
                isUsingSyncedHealthFallback: isUsingSyncedHealthFallback,
                syncedHealthSourceLabel: syncedHealthSourceLabel,
                bmrCalories: bmrCalories,
                burnedBaselineCaloriesToday: burnedBaselineCaloriesToday,
                burnedCaloriesToday: burnedCaloriesToday,
                activeBurnedCaloriesToday: activeBurnedCaloriesToday,
                isUsingHealthDerivedBMR: isUsingHealthDerivedBMR
            )
        }
        .sheet(isPresented: $isShowingCalorieBalanceAdjustment) {
            CalorieBalanceAdjustmentSheet(
                balance: calorieBalanceRemainingCalories,
                isBalancingEnabled: isCalorieBalancingEnabled,
                onSave: onAdjustCalorieBalance
            )
        }
        .sheet(isPresented: $isShowingCalorieBalanceResetConfirmation) {
            calorieBalanceResetSheet
        }
        .sheet(isPresented: $isShowingEnergyProfileEditor) {
            energyProfileEditorSheet
        }
        .sheet(item: $selectedEnergyProfileField) { field in
            energyProfileFieldEditor(field)
        }
        .onChange(of: isWeeklyRateFocused) { wasFocused, isFocused in
            if wasFocused, !isFocused {
                finishProfileWeeklyRateEditing()
            } else if isFocused {
                weeklyRateText = formattedProfileWeeklyRate(weeklyPoundChangeBinding.wrappedValue)
            }
        }
    }

    private var planningModeSection: some View {
        VStack(spacing: 10) {
            ForEach(CaloriePlanningMode.allCases) { mode in
                Button {
                    caloriePlanningModeRaw = mode.rawValue
                    Haptics.impact(.light)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: mode == .weightGoal ? "scalemass.fill" : "flame.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(caloriePlanningModeRaw == mode.rawValue ? AppTheme.accent : secondaryTextColor)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(mode.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(titleColor)
                            Text(mode.subtitle)
                                .font(.caption)
                                .foregroundStyle(secondaryTextColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        Image(systemName: caloriePlanningModeRaw == mode.rawValue ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(caloriePlanningModeRaw == mode.rawValue ? AppTheme.accent : secondaryTextColor.opacity(0.5))
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(controlSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(
                                        caloriePlanningModeRaw == mode.rawValue
                                            ? AppTheme.accent.opacity(0.65)
                                            : secondaryTextColor.opacity(0.12),
                                        lineWidth: 1
                                    )
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var weightGoalSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Change per week")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(titleColor)

                profileSignedWeightRateControl

                Text("Negative loses weight, 0 maintains, and positive gains weight. Range: −2.00 to +2.00 lb/week.")
                    .font(.caption)
                    .foregroundStyle(secondaryTextColor)
            }

            if weightGoalState.estimateConfidence == .starting {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Starting activity estimate")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(titleColor)

                    Picker("Activity Level", selection: $weightGoalState.activityLevel) {
                        ForEach(TDEEActivityLevel.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    .pickerStyle(.menu)

                    Text("Used only until enough food and weight history replaces the calculator estimate.")
                        .font(.caption)
                        .foregroundStyle(secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                statPill(title: "Learned TDEE", value: "\(adaptiveTDEECalories) cal")
                statPill(title: "Daily target", value: "\(adaptiveCalorieTarget) cal")
                statPill(title: "Confidence", value: weightGoalState.estimateConfidence.rawValue)
            }

            Text(weightGoalTargetFormulaText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)

            Text(adaptiveProgressText)
                .font(.caption)
                .foregroundStyle(secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)

            Text("For the best estimate, log all food and weigh in at least 3–4 times per week. Existing history is used immediately when available.")
                .font(.caption)
                .foregroundStyle(secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var weeklyPoundChangeBinding: Binding<Double> {
        Binding(
            get: {
                let pounds = weightGoalState.weeklyChangePounds
                    ?? weightGoalState.weeklyRateFraction * referenceWeightPounds
                return abs(pounds) < 0.125 ? 0 : pounds
            },
            set: { pounds in
                let bounded = min(max(pounds, -2), 2)
                weightGoalState.weeklyChangePounds = bounded
                weightGoalState.weeklyRateFraction = bounded / referenceWeightPounds
            }
        )
    }

    private var weightGoalTargetFormulaText: String {
        let adjustment = adaptiveCalorieTarget - adaptiveTDEECalories
        let sign = adjustment >= 0 ? "+" : "-"
        return "\(adaptiveTDEECalories) TDEE \(sign) \(abs(adjustment)) goal adjustment = \(adaptiveCalorieTarget) target"
    }

    private var referenceWeightPounds: Double {
        max(
            weightGoalState.trendWeightPounds
                ?? healthProfile.map { Double($0.weightPounds) }
                ?? (manualProfileWeightPounds > 0 ? Double(manualProfileWeightPounds) : nil)
                ?? weightGoalState.targetWeightPounds
                ?? 170,
            1
        )
    }

    private var profileSignedWeightRateControl: some View {
        HStack(spacing: 0) {
            profileQuarterStepButton(systemName: "minus", direction: -1)

            Divider()
                .overlay(secondaryTextColor.opacity(0.25))
                .padding(.vertical, 10)

            TextField("0.00", text: profileWeeklyRateTextBinding)
            .keyboardType(.numbersAndPunctuation)
            .focused($isWeeklyRateFocused)
            .font(.title3.monospacedDigit().weight(.bold))
            .foregroundStyle(titleColor)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)

            Text("lb/wk")
                .font(.caption.weight(.semibold))
                .foregroundStyle(secondaryTextColor)

            Divider()
                .overlay(secondaryTextColor.opacity(0.25))
                .padding(.vertical, 10)
                .padding(.leading, 10)

            profileQuarterStepButton(systemName: "plus", direction: 1)
        }
        .frame(height: 54)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(controlSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(AppTheme.accent.opacity(0.45), lineWidth: 1)
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Weekly weight change")
    }

    private func profileQuarterStepButton(systemName: String, direction: Double) -> some View {
        Button {
            let current = weeklyPoundChangeBinding.wrappedValue
            let scaled = current * 4
            let isOnQuarter = abs(scaled.rounded() - scaled) < 0.0001
            let nextScaled = isOnQuarter
                ? scaled.rounded() + direction
                : scaled.rounded()
            weeklyPoundChangeBinding.wrappedValue = min(max(nextScaled / 4, -2), 2)
            weeklyRateText = formattedProfileWeeklyRate(weeklyPoundChangeBinding.wrappedValue)
            Haptics.impact(.light)
        } label: {
            Image(systemName: systemName)
                .font(.headline.weight(.semibold))
                .foregroundStyle(titleColor)
                .frame(width: 50, height: 54)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(direction < 0 ? weeklyPoundChangeBinding.wrappedValue <= -2 : weeklyPoundChangeBinding.wrappedValue >= 2)
    }

    private var profileWeeklyRateTextBinding: Binding<String> {
        Binding(
            get: {
                isWeeklyRateFocused
                    ? weeklyRateText
                    : formattedProfileWeeklyRate(weeklyPoundChangeBinding.wrappedValue)
            },
            set: { text in
                weeklyRateText = text
                guard let parsed = Double(text), parsed.isFinite else { return }
                weeklyPoundChangeBinding.wrappedValue = min(max(parsed, -2), 2)
            }
        )
    }

    private func finishProfileWeeklyRateEditing() {
        if let parsed = Double(weeklyRateText), parsed.isFinite {
            weeklyPoundChangeBinding.wrappedValue = min(max(parsed, -2), 2)
        }
        weeklyRateText = formattedProfileWeeklyRate(weeklyPoundChangeBinding.wrappedValue)
    }

    private func formattedProfileWeeklyRate(_ value: Double) -> String {
        String(format: value > 0 ? "+%.2f" : "%.2f", value)
    }

    private func sectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        sectionCard(title: title, trailing: { EmptyView() }, content: content)
    }

    private func sectionCard<Content: View, Trailing: View>(
        title: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(titleColor)

                Spacer(minLength: 0)

                trailing()
            }

            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(cardBackground)
    }

    private var bodyProfileSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(bodyProfileSummaryText)
                .font(.caption)
                .foregroundStyle(secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)

            if bmrSourceRaw != ContentView.BMRSource.manual.rawValue, let healthProfile {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    if isHealthProfileLocked {
                        healthValueChip(title: "Age", value: "\(healthProfile.bmrProfile.age)")
                        healthValueChip(title: "Sex", value: healthProfile.bmrProfile.sex.title)
                        healthValueChip(title: "Height", value: healthProfile.heightDisplay)
                        healthValueChip(title: "Weight", value: healthProfile.weightDisplay)
                    } else {
                        editableHealthValueChip(
                            title: "Age",
                            value: "\(healthProfile.bmrProfile.age)",
                            field: .age
                        )
                        editableHealthValueChip(
                            title: "Sex",
                            value: healthProfile.bmrProfile.sex.title,
                            field: .sex
                        )
                        editableHealthValueChip(
                            title: "Height",
                            value: healthProfile.heightDisplay,
                            field: .height
                        )
                        editableHealthValueChip(
                            title: "Weight",
                            value: healthProfile.weightDisplay,
                            field: .weight
                        )
                    }
                }
            } else if bmrSourceRaw != ContentView.BMRSource.manual.rawValue {
                Text("Choose a body profile source to calculate your resting calories.")
                    .font(.subheadline)
                    .foregroundStyle(secondaryTextColor)
            }

            HStack(spacing: 10) {
                statPill(title: "BMR", value: bmrCalories.map { "\($0) cal" } ?? "--")
                statPill(title: "Burned", value: "\(burnedCaloriesToday) cal")
                statPill(title: "Activity", value: "\(activeBurnedCaloriesToday) cal")
            }

            Button {
                isShowingEnergyProfileEditor = true
                Haptics.impact(.light)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: bodyProfileSourceIcon)
                        .frame(width: 20)
                    Text("Change Source")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(bodyProfileSourceTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(secondaryTextColor)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(secondaryTextColor)
                }
                .foregroundStyle(titleColor)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(controlSurface)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var bodyProfileSourceTitle: String {
        switch ContentView.BMRSource(rawValue: bmrSourceRaw) ?? .automatic {
        case .automatic: return "Health"
        case .bodyDetails: return "Details"
        case .manual: return "Manual BMR"
        }
    }

    private var bodyProfileSourceIcon: String {
        switch ContentView.BMRSource(rawValue: bmrSourceRaw) ?? .automatic {
        case .automatic: return "heart.fill"
        case .bodyDetails: return "person.crop.circle"
        case .manual: return "number"
        }
    }

    private var isHealthProfileLocked: Bool {
        (healthAuthorizationState == .connected || isUsingSyncedHealthFallback)
            && !isUsingManualBodyProfile
    }

    private func editableHealthValueChip(
        title: String,
        value: String,
        field: EnergyProfileField
    ) -> some View {
        Button {
            prepareBodyDetailsForEditing()
            selectedEnergyProfileField = field
            Haptics.impact(.light)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(secondaryTextColor)
                HStack(spacing: 4) {
                    Text(value)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(titleColor)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(secondaryTextColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(controlSurface)
            )
        }
        .buttonStyle(.plain)
    }

    private func prepareBodyDetailsForEditing() {
        guard let profile = healthProfile?.bmrProfile else {
            bmrSourceRaw = ContentView.BMRSource.bodyDetails.rawValue
            return
        }

        manualProfileAge = profile.age
        manualProfileHeightFeet = profile.heightFeet
        manualProfileHeightInches = profile.heightInches
        manualProfileWeightPounds = profile.weightPounds
        manualProfileSexRaw = profile.sex.rawValue
        bmrSourceRaw = ContentView.BMRSource.bodyDetails.rawValue
    }

    private func energyProfileFieldEditor(_ field: EnergyProfileField) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                Text(fieldEditorDescription(field))
                    .font(.subheadline)
                    .foregroundStyle(secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)

                switch field {
                case .age:
                    profileNumberField(
                        value: $manualProfileAge,
                        placeholder: "30",
                        suffix: "years"
                    )
                case .sex:
                    Picker("Sex", selection: $manualProfileSexRaw) {
                        ForEach(BMRSex.allCases) { sex in
                            Text(sex.title).tag(sex.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                case .height:
                    HStack(spacing: 12) {
                        profileNumberField(
                            value: $manualProfileHeightFeet,
                            placeholder: "5",
                            suffix: "ft"
                        )
                        profileNumberField(
                            value: $manualProfileHeightInches,
                            placeholder: "10",
                            suffix: "in"
                        )
                    }
                case .weight:
                    profileNumberField(
                        value: $manualProfileWeightPounds,
                        placeholder: "170",
                        suffix: "lb"
                    )
                }

                Spacer()
            }
            .padding(22)
            .background(profileSurfacePrimary.ignoresSafeArea())
            .navigationTitle(field.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        selectedEnergyProfileField = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        selectedEnergyProfileField = nil
                    }
                    .disabled(!isValid(field))
                }
            }
        }
        .presentationDetents([.height(field == .height ? 340 : 300)])
        .presentationDragIndicator(.visible)
    }

    private func fieldEditorDescription(_ field: EnergyProfileField) -> String {
        switch field {
        case .age:
            return "Age is used to calculate resting energy expenditure."
        case .sex:
            return "Choose the sex-specific constant used by the Mifflin–St Jeor equation."
        case .height:
            return "Height is used to calculate resting energy expenditure."
        case .weight:
            return "This weight initializes calorie calculations. Logged weigh-ins will continue refining your expenditure."
        }
    }

    private func profileNumberField(
        value: Binding<Int>,
        placeholder: String,
        suffix: String
    ) -> some View {
        VStack(spacing: 8) {
            TextField(placeholder, value: value, format: .number)
                .keyboardType(.numberPad)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .foregroundStyle(titleColor)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(controlSurface)
                )
            Text(suffix)
                .font(.caption.weight(.semibold))
                .foregroundStyle(secondaryTextColor)
        }
    }

    private func isValid(_ field: EnergyProfileField) -> Bool {
        switch field {
        case .age:
            return (13...100).contains(manualProfileAge)
        case .sex:
            return BMRSex(rawValue: manualProfileSexRaw) != nil
        case .height:
            return (3...8).contains(manualProfileHeightFeet)
                && (0...11).contains(manualProfileHeightInches)
        case .weight:
            return (60...700).contains(manualProfileWeightPounds)
        }
    }

    private var energyProfileEditorSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Energy Profile", selection: $bmrSourceRaw) {
                        Text("Health").tag(ContentView.BMRSource.automatic.rawValue)
                        Text("Details").tag(ContentView.BMRSource.bodyDetails.rawValue)
                        Text("Enter BMR").tag(ContentView.BMRSource.manual.rawValue)
                    }
                    .pickerStyle(.segmented)

                    if bmrSourceRaw == ContentView.BMRSource.manual.rawValue {
                        DeficitGoalEditor(
                            deficitCalories: $manualBMRCalories,
                            title: "Resting calories",
                            subtitle: "Your directly entered BMR",
                            helperText: "Use this if you know your measured or preferred BMR.",
                            accent: AppTheme.accent,
                            minCalories: 800,
                            maxCalories: 4000
                        )
                    } else if bmrSourceRaw == ContentView.BMRSource.automatic.rawValue {
                        if healthAuthorizationState != .connected || healthProfile == nil {
                            Button(action: onRequestHealthAccess) {
                                Label(
                                    healthAuthorizationState == .connected
                                        ? "Refresh Apple Health"
                                        : "Connect Apple Health",
                                    systemImage: "heart.fill"
                                )
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accent)
                        }
                        Text(
                            healthProfile == nil
                                ? "A complete Health profile is not available. Refresh access or choose Details above to enter the missing information."
                                : "Body details are read from Apple Health. Choose Details above to enter or override them here."
                        )
                            .font(.subheadline)
                            .foregroundStyle(secondaryTextColor)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        manualBodyDetailsEditor
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(profileSurfacePrimary.ignoresSafeArea())
            .navigationTitle("Energy Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        isShowingEnergyProfileEditor = false
                    }
                    .disabled(!isEnergyProfileValid)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var isEnergyProfileValid: Bool {
        switch ContentView.BMRSource(rawValue: bmrSourceRaw) ?? .automatic {
        case .automatic:
            return healthProfile != nil
        case .bodyDetails:
            return (13...100).contains(manualProfileAge)
                && BMRSex(rawValue: manualProfileSexRaw) != nil
                && (3...8).contains(manualProfileHeightFeet)
                && (0...11).contains(manualProfileHeightInches)
                && (60...700).contains(manualProfileWeightPounds)
        case .manual:
            return (800...4000).contains(manualBMRCalories)
        }
    }

    private var manualBodyDetailsEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Fill in anything Health cannot provide")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(titleColor)

            Picker("Sex", selection: $manualProfileSexRaw) {
                ForEach(BMRSex.allCases) { sex in
                    Text(sex.title).tag(sex.rawValue)
                }
            }
            .pickerStyle(.segmented)

            profileLabeledNumberField(title: "Age", value: $manualProfileAge, suffix: "years")

            HStack(spacing: 12) {
                profileLabeledNumberField(title: "Height", value: $manualProfileHeightFeet, suffix: "ft")
                profileLabeledNumberField(title: "Inches", value: $manualProfileHeightInches, suffix: "in")
            }

            profileLabeledNumberField(title: "Weight", value: $manualProfileWeightPounds, suffix: "lb")

            Text("These details calculate BMR with Mifflin–St Jeor and personalize activity estimates. You can switch to a direct BMR above at any time.")
                .font(.caption)
                .foregroundStyle(secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(controlSurface)
        )
    }

    private func profileLabeledNumberField(
        title: String,
        value: Binding<Int>,
        suffix: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(secondaryTextColor)

            HStack {
                TextField("—", value: value, format: .number)
                    .keyboardType(.numberPad)
                    .font(.body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(titleColor)
                Text(suffix)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(secondaryTextColor)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(profileSurfacePrimary.opacity(0.55))
            )
        }
        .frame(maxWidth: .infinity)
    }

    private var calorieGoalsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Goal Type", selection: $goalTypeRaw) {
                Text("Deficit").tag("deficit")
                Text("Surplus").tag("surplus")
                Text("Fixed").tag("fixed")
            }
            .pickerStyle(.segmented)

            if goalTypeRaw == "surplus" {
                DeficitGoalEditor(
                    deficitCalories: $surplusCalories,
                    title: "Surplus Goal",
                    subtitle: "Added to burned calories",
                    helperText: nil,
                    accent: AppTheme.accent
                )
            } else if goalTypeRaw == "fixed" {
                DeficitGoalEditor(
                    deficitCalories: $fixedGoalCalories,
                    title: "Fixed Calorie Goal",
                    subtitle: "Total calories to eat each day",
                    helperText: nil,
                    accent: AppTheme.accent,
                    maxCalories: 6000
                )
            } else {
                DeficitGoalEditor(
                    deficitCalories: $deficitCalories,
                    title: "Deficit Goal",
                    subtitle: "Subtracted from burned calories",
                    helperText: nil,
                    accent: AppTheme.accent
                )
            }

            if goalTypeRaw != "fixed" {
                Toggle(isOn: $useWeekendDeficit) {
                    Text("Different goal on weekend")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(titleColor)
                }

                if useWeekendDeficit {
                    DeficitGoalEditor(
                        deficitCalories: $weekendDeficitCalories,
                        title: goalTypeRaw == "surplus" ? "Weekend Surplus" : "Weekend Deficit",
                        subtitle: "Used on Saturday & Sunday",
                        helperText: nil,
                        accent: AppTheme.accent
                    )
                }
            }

            if healthAuthorizationState == .connected, isUsingHealthDerivedBMR, goalTypeRaw != "fixed" {
                Text("Burned today includes BMR plus active calories (steps and exercise) personalized with your available profile data.")
                    .font(.caption)
                    .foregroundStyle(secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var bodyProfileSummaryText: String {
        if isUsingSyncedHealthFallback {
            return "Using Health body details synced from \(syncedHealthSourceLabel ?? "another device")."
        }
        if isUsingManualBodyProfile {
            return "Using the body details you entered."
        }
        if isUsingHealthDerivedBMR {
            return "Using body details from Apple Health."
        }
        return "Using your directly entered BMR."
    }

    private var smartAdjustmentSection: some View {
        Text(smartAdjustmentSummaryText)
            .font(.subheadline)
            .foregroundStyle(Color.white.opacity(0.45))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var smartAdjustmentHeaderControls: some View {
        HStack(spacing: 10) {
            Button {
                isShowingSmartAdjustmentInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Smart adjustment details")

            Toggle("", isOn: $isCalibrationEnabled)
                .labelsHidden()
                .accessibilityLabel("Enable smart adjustment")
        }
    }

    private var smartAdjustmentSummaryText: String {
        if let calibrationSkipReason, !calibrationSkipReason.isEmpty {
            return "Smart adjustment pending: \(calibrationSkipReason)"
        }

        if calibrationStatusText.localizedCaseInsensitiveContains("applied") {
            if calibrationOffsetCalories == 0 {
                return "No adjustment needed this week."
            }
            return "Adjusted by \(String(format: "%+d", calibrationOffsetCalories)) cal/day this week."
        }

        return "Smart adjustment pending: no adjustment applied yet."
    }

    private var calorieBalancingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(calorieBalancingSummaryText)
                .font(.subheadline)
                .foregroundStyle(Color.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)

            if calorieBalanceDroppedCalories != 0 {
                Text("\(abs(calorieBalanceDroppedCalories)) cal dropped above the \(CalorieBalanceState.maximumBalance) cal balance limit.")
                    .font(.caption)
                    .foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if calorieBalanceRemainingCalories != 0 {
                Button {
                    isShowingCalorieBalanceAdjustment = true
                    Haptics.impact(.light)
                } label: {
                    Text("Adjust Balance")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(titleColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(controlSurface.opacity(0.95))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Button {
                isShowingCalorieBalanceResetConfirmation = true
                Haptics.impact(.light)
            } label: {
                Text("Reset Balance")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(controlSurface.opacity(0.95))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isCalorieBalancingEnabled && calorieBalanceRemainingCalories == 0 && calorieBalanceDroppedCalories == 0)
        }
    }

    private var calorieBalanceResetSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Reset balance?")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(titleColor)

                Text("This clears your saved calorie\nbalance.")
                    .font(.subheadline)
                    .foregroundStyle(secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 12) {
                Button(role: .destructive) {
                    isShowingCalorieBalanceResetConfirmation = false
                    onResetCalorieBalance()
                } label: {
                    Text("Reset Balance")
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
                    isShowingCalorieBalanceResetConfirmation = false
                } label: {
                    Text("Cancel")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(titleColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(controlSurface.opacity(0.95))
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
        .presentationBackground(profileSurfacePrimary)
    }

    private var calorieBalancingSummaryText: String {
        guard isCalorieBalancingEnabled else {
            if calorieBalanceRemainingCalories == 0 {
                return isCalorieBalancingForCut
                    ? "Off, but observing. Turn it on to balance out calories you eat above \(calorieBalanceCountsOverGoal ? "your goal" : "what you burn")."
                    : "Off, but observing. Turn it on to smooth future over/under days."
            }
            return "Off, but observing. \(abs(calorieBalanceRemainingCalories)) saved calories are ready to smooth when enabled."
        }

        guard calorieBalanceRemainingCalories != 0 else {
            return isCalorieBalancingForCut
                ? "On. Only calories you eat above \(calorieBalanceCountsOverGoal ? "your goal" : "what you burn") get balanced out."
                : "On. No balance to adjust."
        }

        guard calorieBalanceEstimatedDays > 0 else {
            return "On. \(abs(calorieBalanceRemainingCalories)) cal tracked, too small to adjust your goal."
        }

        let direction = calorieBalanceDailyAdjustmentCalories > 0 ? "subtracting" : "adding"
        return "\(direction.capitalized) \(abs(calorieBalanceDailyAdjustmentCalories)) cal/day. About \(calorieBalanceEstimatedDays) \(calorieBalanceEstimatedDays == 1 ? "day" : "days") left."
    }

    private var nutrientGoalsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(trackedNutrientKeys, id: \.self) { key in
                let nutrient = NutrientCatalog.definition(for: key)
                let label = nutrient.unit.uppercased() == "CALORIES" ? nutrient.name : "\(nutrient.name) (\(nutrient.unit))"
                goalField(
                    title: label,
                    subtitle: nil,
                    value: nutrientGoalBinding(for: key),
                    onDecrement: { adjustNutrientGoal(for: key, delta: -nutrient.step) },
                    onIncrement: { adjustNutrientGoal(for: key, delta: nutrient.step) }
                )
            }
        }
    }

    private func goalField(title: String, subtitle: String?, value: Binding<Int>, onDecrement: @escaping () -> Void, onIncrement: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(titleColor)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.30))
                }
            }

            Spacer(minLength: 0)

            goalControl(value: value, onDecrement: onDecrement, onIncrement: onIncrement)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
    }

    private func healthValueChip(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.40))

            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.11), lineWidth: 1)
        )
    }

    private func goalControl(value: Binding<Int>, onDecrement: @escaping () -> Void, onIncrement: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: onDecrement) {
                Image(systemName: "minus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 34, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(.plain)

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 1, height: 18)
                .padding(.horizontal, 4)

            TextField("", value: value, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.body.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.96))
                .frame(minWidth: 64, idealWidth: 74, maxWidth: 86)

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 1, height: 18)
                .padding(.horizontal, 4)

            Button(action: onIncrement) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 34, height: 30)
                    .background(Circle().fill(AppTheme.accent))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
    }

    private func adjustNutrientGoal(for key: String, delta: Int) {
        let definition = NutrientCatalog.definition(for: key)
        let current = nutrientGoals[key] ?? definition.defaultGoal
        nutrientGoals[key] = min(max(current + delta, definition.minGoal), definition.maxGoal)
        Haptics.selection()
    }

    private func nutrientGoalBinding(for key: String) -> Binding<Int> {
        let definition = NutrientCatalog.definition(for: key)
        return Binding(
            get: { nutrientGoals[key] ?? definition.defaultGoal },
            set: { nutrientGoals[key] = min(max($0, definition.minGoal), definition.maxGoal) }
        )
    }

    private func statPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.40))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.title3.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .monospacedDigit()
                .foregroundStyle(titleColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.11), lineWidth: 1)
        )
    }
}

struct SmartAdjustmentInfoView: View {
    let isCalibrationEnabled: Bool
    let calibrationOffsetCalories: Int
    let calibrationStatusText: String
    let calibrationSkipReason: String?
    let calibrationLastRunText: String
    let calibrationNextRunText: String
    let calibrationConfidenceText: String
    let calibrationAppliedWeekCount: Int
    let calibrationDataQualityPasses: Int
    let calibrationDataQualityChecks: Int
    let smartAdjustmentInsight: SmartAdjustmentInsight
    let tdeeAnalyticsInsight: TDEEAnalyticsInsight
    let healthAuthorizationState: HealthKitService.AuthorizationState
    let healthProfile: HealthKitService.SyncedProfile?
    let isUsingSyncedHealthFallback: Bool
    let syncedHealthSourceLabel: String?
    let bmrCalories: Int?
    let burnedBaselineCaloriesToday: Int
    let burnedCaloriesToday: Int
    let activeBurnedCaloriesToday: Int
    let isUsingHealthDerivedBMR: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appThemeStyle") private var appThemeStyleRaw: String = AppThemeStyle.ember.rawValue

    private var themeStyle: AppThemeStyle { AppThemeStyle(rawValue: appThemeStyleRaw) ?? .ember }
    private var surface: Color { AppTheme.cardSurface(for: themeStyle) }
    private var titleColor: Color {
        AppUI.isCanopy ? Canopy.ink : themeStyle == .blueprint ? Color(red: 0.95, green: 0.96, blue: 0.98) : Color(red: 0.961, green: 0.941, blue: 0.902)
    }
    private var secondaryTextColor: Color {
        AppUI.isCanopy ? Canopy.secondary : colorScheme == .dark ? AppTheme.secondaryText : Color(red: 0.45, green: 0.42, blue: 0.38)
    }
    private var appliedOffsetCalories: Int { isCalibrationEnabled ? calibrationOffsetCalories : 0 }
    private var calculatedTDEECalories: Int? { smartAdjustmentInsight.freshTDEECalories }
    private var projectedOffsetCalories: Int? { smartAdjustmentInsight.projectedOffsetCalories }
    private var projectedStepCalories: Int? { smartAdjustmentInsight.projectedOffsetStepCalories }
    private var predictionTitle: String {
        guard let step = projectedStepCalories else { return "Needs more data" }
        if step > 10 { return "Likely to go up" }
        if step < -10 { return "Likely to go down" }
        return "Likely to stay close"
    }
    private var predictionSymbol: String {
        guard let step = projectedStepCalories else { return "clock" }
        if step > 10 { return "arrow.up.right" }
        if step < -10 { return "arrow.down.right" }
        return "equal"
    }
    private var splitTotalCalories: Int {
        max(tdeeAnalyticsInsight.energyComponents.reduce(0) { $0 + max($1.calories, 0) }, 1)
    }

    var body: some View {
        if AppUI.isCanopy {
            CanopySheet(closesWithDone: true) { canopyBody }
        } else {
            originalBody
        }
    }

    private var canopyBody: some View {
        CanopyScreen(title: "Smart adjustment", collapsedSubtitle: predictionTitle) {
            VStack(spacing: 2) {
                Text(signedCalories(projectedStepCalories))
                    .font(.system(size: 46, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text(predictionTitle).foregroundStyle(Canopy.headSecondary)
                Text("Next check: \(calibrationNextRunText)")
                    .font(.footnote)
                    .foregroundStyle(Canopy.headSecondary)
                    .padding(.top, 6)
            }
            .accessibilityElement(children: .combine)
        } rows: {
            CanopySectionTitle(title: "What you burn, over 30 days")
            if tdeeAnalyticsInsight.isAvailable {
                canopyRow("Burned a day", calorieText(tdeeAnalyticsInsight.tdeeCalories) + " cal")
                canopyRow("Eaten a day", calorieText(tdeeAnalyticsInsight.averageIntakeCalories) + " cal")
                canopyRow("Recorded burn", calorieText(tdeeAnalyticsInsight.averageRecordedBurnCalories) + " cal")
                canopyRow("Energy from weight change", signedCalorieText(tdeeAnalyticsInsight.dailyWeightEnergyCalories) + " cal")
                canopyRow("Weight change", weightChange(tdeeAnalyticsInsight.weightChangePounds))
                CanopySectionTitle(title: "Where it goes")
                stackedSplitBar.listRowSeparator(.hidden)
                ForEach(tdeeAnalyticsInsight.energyComponents) { splitRow($0) }
            } else {
                unavailableBlock(tdeeAnalyticsInsight.unavailableReason).listRowSeparator(.hidden)
            }
            CanopySectionTitle(title: "Adjustment")
            canopyRow("Now", signedCalorieText(appliedOffsetCalories) + " cal")
            canopyRow("Projected", signedCalorieText(projectedOffsetCalories) + " cal")
            canopyRow("Off by this week", signedCalorieText(smartAdjustmentInsight.dailyErrorCalories) + " cal")
            CanopySectionTitle(title: "Based on")
            canopyRow("Days with food logged", "\(tdeeAnalyticsInsight.loggedIntakeDays) of \(tdeeAnalyticsInsight.windowDayCount)")
            canopyRow("Days with calories burned", "\(tdeeAnalyticsInsight.loggedBurnDays) of \(tdeeAnalyticsInsight.windowDayCount)")
            canopyRow("Weigh-ins", "\(tdeeAnalyticsInsight.weighInCount)")
            canopyRow("Weigh-ins, last two weeks", "\(smartAdjustmentInsight.priorWeighInCount) and \(smartAdjustmentInsight.currentWeighInCount)")
            canopyRow("Resting burn formula", bmrCalories == nil ? "--" : "Mifflin")
        }
    }

    private func canopyRow(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).monospacedDigit().foregroundStyle(Canopy.ink) }
    }

    private var originalBody: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    predictionCard
                    thirtyDayTDEECard
                    energySplitCard
                    calculationCard
                }
                .padding(18)
            }
            .background(
                LinearGradient(
                    colors: AppTheme.sheetBackgroundGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Smart Adjustment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private var predictionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: predictionSymbol)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white.opacity(0.08)))

                VStack(alignment: .leading, spacing: 4) {
                    Text(predictionTitle)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(titleColor)
                    Text("Next check: \(calibrationNextRunText)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.48))
                }

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 3) {
                    Text(signedCalories(projectedStepCalories))
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.accent)
                    Text("projected")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.46))
                }
            }

        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AppTheme.accent.opacity(0.30), lineWidth: 1)
        )
    }

    private var thirtyDayTDEECard: some View {
        infoCard(title: "30-Day TDEE") {
            if tdeeAnalyticsInsight.isAvailable {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(calories(tdeeAnalyticsInsight.tdeeCalories))
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(titleColor)
                    Text("cal/day")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(secondaryTextColor)
                }

                detailGrid([
                    ("Avg eaten", calorieText(tdeeAnalyticsInsight.averageIntakeCalories)),
                    ("Weight energy", signedCalorieText(tdeeAnalyticsInsight.dailyWeightEnergyCalories)),
                    ("Smoothed weight", weightChange(tdeeAnalyticsInsight.weightChangePounds)),
                    ("Recorded burn", calorieText(tdeeAnalyticsInsight.averageRecordedBurnCalories))
                ])
            } else {
                unavailableBlock(tdeeAnalyticsInsight.unavailableReason)
            }
        }
    }

    private var energySplitCard: some View {
        infoCard(title: "TDEE Split") {
            if tdeeAnalyticsInsight.isAvailable {
                stackedSplitBar

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(tdeeAnalyticsInsight.energyComponents) { component in
                        splitRow(component)
                    }
                }
            } else {
                unavailableBlock(tdeeAnalyticsInsight.unavailableReason)
            }
        }
    }

    private var calculationCard: some View {
        infoCard(title: "30-Day Inputs") {
            detailGrid([
                ("Food days", "\(tdeeAnalyticsInsight.loggedIntakeDays)/\(tdeeAnalyticsInsight.windowDayCount)"),
                ("Burn days", "\(tdeeAnalyticsInsight.loggedBurnDays)/\(tdeeAnalyticsInsight.windowDayCount)"),
                ("Weigh-ins", "\(tdeeAnalyticsInsight.weighInCount)"),
                ("BMR formula", bmrCalories == nil ? "--" : "Mifflin")
            ])

            detailGrid([
                ("Current offset", signedCalorieText(appliedOffsetCalories)),
                ("Projected offset", signedCalorieText(projectedOffsetCalories)),
                ("Weekly model miss", signedCalorieText(smartAdjustmentInsight.dailyErrorCalories)),
                ("Weekly weigh-ins", "\(smartAdjustmentInsight.priorWeighInCount)+\(smartAdjustmentInsight.currentWeighInCount)")
            ])
        }
    }

    private var stackedSplitBar: some View {
        GeometryReader { proxy in
            HStack(spacing: 3) {
                ForEach(tdeeAnalyticsInsight.energyComponents) { component in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(component.color)
                        .frame(width: max(proxy.size.width * CGFloat(max(component.calories, 0)) / CGFloat(splitTotalCalories), 4))
                }
            }
        }
        .frame(height: 18)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
    }

    private func splitRow(_ component: TDEEAnalyticsInsight.EnergyComponent) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(component.color)
                .frame(width: 9, height: 9)

            Text(component.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(titleColor)

            Spacer(minLength: 0)

            Text("\(component.calories)")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(titleColor)

            Text(splitPercent(component.calories))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func unavailableBlock(_ reason: String?) -> some View {
        Text(reason ?? "--")
            .font(.subheadline)
            .foregroundStyle(secondaryTextColor)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func calorieText(_ value: Int?) -> String {
        guard let value else { return "--" }
        return "\(value)"
    }

    private func signedCalorieText(_ value: Int?) -> String {
        guard let value else { return "--" }
        return String(format: "%+d", value)
    }

    private func splitPercent(_ value: Int) -> String {
        guard splitTotalCalories > 0 else { return "--" }
        let percent = Double(max(value, 0)) / Double(splitTotalCalories) * 100.0
        return "\(Int(percent.rounded()))%"
    }

    private func calories(_ value: Int?) -> String {
        guard let value else { return "--" }
        return "\(value)"
    }

    private func signedCalories(_ value: Int?) -> String {
        guard let value else { return "--" }
        return String(format: "%+d", value)
    }

    private func weightChange(_ value: Double?) -> String {
        guard let value else { return "--" }
        return String(format: "%+.2f lb", value)
    }

    private func infoCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(titleColor)

            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(secondaryTextColor.opacity(0.18), lineWidth: 1)
        )
    }

    private func detailGrid(_ items: [(String, String)]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                miniStat(title: item.0, value: item.1)
            }
        }
    }

    private func miniStat(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.42))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(value)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .foregroundStyle(titleColor)
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
    }

}
