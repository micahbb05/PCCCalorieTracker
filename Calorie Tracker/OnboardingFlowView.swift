import SwiftUI

struct OnboardingFlowView: View {
    @Binding var currentPage: Int
    @Binding var caloriePlanningModeRaw: String
    @Binding var weightGoalState: WeightGoalState
    @Binding var deficitCalories: Int
    @Binding var goalTypeRaw: String
    @Binding var surplusCalories: Int
    @Binding var fixedGoalCalories: Int
    @Binding var manualBMRCalories: Int
    @Binding var bmrSourceRaw: String
    @Binding var manualProfileAge: Int
    @Binding var manualProfileSexRaw: String
    @Binding var manualProfileHeightFeet: Int
    @Binding var manualProfileHeightInches: Int
    @Binding var manualProfileWeightPounds: Int
    @Binding var trackedNutrientKeys: [String]
    @Binding var nutrientGoals: [String: Int]
    let availableNutrients: [NutrientDefinition]
    let healthAuthorizationState: HealthKitService.AuthorizationState
    let healthProfile: HealthKitService.SyncedProfile?
    let hasRequestedHealthAccess: Bool
    let backgroundTop: Color
    let backgroundBottom: Color
    let surfacePrimary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onRequestHealthAccess: () -> Void
    let onSkip: () -> Void
    let onFinish: () -> Void

    @State private var energySetupRoute = "health"
    @State private var weeklyRateText = ""
    @FocusState private var focusedField: ManualProfileField?

    private enum ManualProfileField {
        case age
        case heightFeet
        case heightInches
        case weight
        case bmr
        case weeklyRate
    }

    private let pageCount = 9

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [backgroundTop, backgroundBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                header

                currentOnboardingCard
                    .id(currentPage)
                    .transition(.opacity)

                footer
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 20)
        }
        .onAppear(perform: ensureNutrientGoalsExist)
        .onChange(of: trackedNutrientKeys) { _, _ in
            ensureNutrientGoalsExist()
        }
        .onChange(of: healthProfile) { _, profile in
            guard profile != nil else { return }
            guard currentPage == 1 || (energySetupRoute == "healthFallback" && (2...5).contains(currentPage)) else {
                return
            }
            completeHealthOnboardingStep()
        }
        .onChange(of: hasRequestedHealthAccess) { _, requested in
            guard currentPage == 1, requested else { return }
            if healthProfile != nil {
                completeHealthOnboardingStep()
            } else {
                energySetupRoute = "healthFallback"
                bmrSourceRaw = ContentView.BMRSource.bodyDetails.rawValue
                withAnimation(.easeInOut(duration: 0.25)) {
                    currentPage = 2
                }
            }
        }
        .onChange(of: healthAuthorizationState) { _, state in
            guard currentPage == 1, state == .connected, healthProfile != nil else { return }
            completeHealthOnboardingStep()
        }
        .onChange(of: currentPage) { _, page in
            focusedField = switch page {
            case 2: .age
            case 4: .heightFeet
            case 5: .weight
            case 6: .bmr
            default: nil
            }
            if page == 7 {
                weeklyRateText = formattedWeeklyRate(onboardingWeeklyPoundsBinding.wrappedValue)
            }
        }
        .onChange(of: focusedField) { oldField, newField in
            if oldField == .weeklyRate, newField != .weeklyRate {
                finishWeeklyRateEditing()
            } else if newField == .weeklyRate {
                weeklyRateText = formattedWeeklyRate(onboardingWeeklyPoundsBinding.wrappedValue)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Button("Done") {
                    focusedField = nil
                }

                Spacer()

                if currentPage != 1 {
                    Button(currentPage == 8 ? "Finish" : "Continue") {
                        focusedField = nil
                        if currentPage == 8 {
                            onFinish()
                        } else {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                currentPage = nextOnboardingPage
                            }
                        }
                    }
                    .disabled(!canContinueCurrentPage)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(headerTitle)
                    .font(.system(size: 32, weight: .bold, design: .default))
                    .foregroundStyle(textPrimary)

                Spacer()

                if currentPage == 0 {
                    Button("Skip", action: onSkip)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textSecondary)
                }
            }

            HStack(spacing: 8) {
                ForEach(0..<pageCount, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(index <= currentPage ? accent.opacity(index == currentPage ? 1 : 0.42) : AppTheme.contrast.opacity(0.12))
                        .frame(maxWidth: .infinity)
                        .frame(height: 5)
                        .animation(.easeInOut(duration: 0.2), value: currentPage)
                }
            }
        }
        .padding(.bottom, 20)
    }

    private var headerTitle: String {
        switch currentPage {
        case 0: return "Welcome"
        case 1: return "Health"
        case 2...6: return "Your Details"
        case 7: return "Your Goal"
        default: return "Nutrients"
        }
    }

    @ViewBuilder
    private var currentOnboardingCard: some View {
        switch currentPage {
        case 0:
            onboardingCard { welcomeSlide }
        case 1:
            onboardingCard { healthSlide }
        case 2:
            onboardingCard { ageSlide }
        case 3:
            onboardingCard { sexSlide }
        case 4:
            onboardingCard { heightSlide }
        case 5:
            onboardingCard { weightSlide }
        case 6:
            onboardingCard { manualBMRSlide }
        case 7:
            onboardingCard { deficitSlide }
        default:
            onboardingCard { nutrientSlide }
        }
    }

    private func onboardingCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(currentPage >= 2 && currentPage <= 6 ? 20 : 24)
            .frame(minHeight: currentPage >= 2 && currentPage <= 6 ? 430 : 500, alignment: .top)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(surfacePrimary.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(textSecondary.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.22), radius: 24, x: 0, y: 12)
    }

    private var welcomeSlide: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Calorie Tracker")
                    .font(.system(size: 38, weight: .bold, design: .default))
                    .foregroundStyle(textPrimary)

                Text("Set up the app once and start logging with calorie goals, Health data, and the nutrients that matter to you.")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(textSecondary)
            }

            VStack(spacing: 14) {
                welcomeFeatureCard(
                    icon: "heart.text.square.fill",
                    title: "Connect Health",
                    detail: "Optional: use Apple Health for automatic BMR and more accurate step-calorie estimates.",
                    tint: Color(red: 0.46, green: 0.90, blue: 0.60)
                )
                welcomeFeatureCard(
                    icon: "target",
                    title: "Choose how goals work",
                    detail: "Set calories directly or choose a weekly weight goal that adapts from your logged intake and weight trend.",
                    tint: accent
                )
                welcomeFeatureCard(
                    icon: "list.bullet.rectangle.portrait.fill",
                    title: "Pick nutrients",
                    detail: "Control which nutrient fields and progress cards appear across the app.",
                    tint: Color(red: 0.96, green: 0.63, blue: 0.28)
                )
            }
        }
    }

    private var healthSlide: some View {
        VStack(alignment: .leading, spacing: 24) {
            slideHeading(
                eyebrow: "Your energy profile",
                title: "Use Apple Health?",
                detail: "Health can securely provide the body details needed for calorie estimates and keep your weight current."
            )

            VStack(spacing: 12) {
                onboardingChoiceButton(
                    icon: "heart.fill",
                    title: "Yes, connect Health",
                    detail: "Fastest setup. You choose exactly what the app can read.",
                    isPrimary: true
                ) {
                    if healthProfile != nil {
                        completeHealthOnboardingStep()
                    } else {
                        onRequestHealthAccess()
                    }
                }

                onboardingChoiceButton(
                    icon: "person.text.rectangle",
                    title: "No, enter my details",
                    detail: "Answer four short questions. You can connect Health later.",
                    isPrimary: false
                ) {
                    energySetupRoute = "manual"
                    if manualProfileAge == 0,
                       manualProfileHeightFeet == 0,
                       manualProfileWeightPounds == 0 {
                        manualProfileSexRaw = ""
                    }
                    bmrSourceRaw = ContentView.BMRSource.bodyDetails.rawValue
                    withAnimation(.easeInOut(duration: 0.25)) {
                        currentPage = 2
                    }
                }

                Button {
                    energySetupRoute = "bmr"
                    bmrSourceRaw = ContentView.BMRSource.manual.rawValue
                    withAnimation(.easeInOut(duration: 0.25)) {
                        currentPage = 6
                    }
                } label: {
                    Text("I already know my BMR")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }

            Text("Your health information stays in Apple Health. The app only reads the categories you approve.")
                .font(.caption)
                .foregroundStyle(textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func completeHealthOnboardingStep() {
        energySetupRoute = "health"
        bmrSourceRaw = ContentView.BMRSource.automatic.rawValue
        focusedField = nil
        withAnimation(.easeInOut(duration: 0.25)) {
            currentPage = 7
        }
    }

    private func onboardingChoiceButton(
        icon: String,
        title: String,
        detail: String,
        isPrimary: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isPrimary ? .white : accent)
                    .frame(width: 32)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(isPrimary ? .white : textPrimary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(isPrimary ? Color.white.opacity(0.72) : textSecondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(isPrimary ? Color.white.opacity(0.8) : textSecondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(isPrimary ? accent : AppTheme.contrast.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(isPrimary ? Color.clear : AppTheme.contrast.opacity(0.08), lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var ageSlide: some View {
        manualQuestionSlide(
            eyebrow: "About you",
            title: "How old are you?",
            detail: energySetupRoute == "healthFallback"
                ? "Health did not provide a complete body profile. Add the missing details now; you can reconnect Health later."
                : "Age is one input in the resting-energy calculation."
        ) {
            largeNumberField(value: $manualProfileAge, placeholder: "Age", suffix: "years", field: .age)
        }
    }

    private var sexSlide: some View {
        manualQuestionSlide(
            eyebrow: "About you",
            title: "Which equation should we use?",
            detail: "Mifflin–St Jeor uses a sex-specific constant. Choose the option used by your medical records."
        ) {
            VStack(spacing: 12) {
                ForEach(BMRSex.allCases) { sex in
                    onboardingChoiceButton(
                        icon: sex == .male ? "person.fill" : "person.fill",
                        title: sex.title,
                        detail: "Use the \(sex.title.lowercased()) Mifflin–St Jeor equation",
                        isPrimary: manualProfileSexRaw == sex.rawValue
                    ) {
                        manualProfileSexRaw = sex.rawValue
                    }
                }
            }
        }
    }

    private var heightSlide: some View {
        manualQuestionSlide(
            eyebrow: "About you",
            title: "How tall are you?",
            detail: "Height helps estimate resting energy needs."
        ) {
            HStack(spacing: 12) {
                largeNumberField(value: $manualProfileHeightFeet, placeholder: "5", suffix: "ft", field: .heightFeet)
                largeNumberField(value: $manualProfileHeightInches, placeholder: "10", suffix: "in", field: .heightInches)
            }
        }
    }

    private var weightSlide: some View {
        manualQuestionSlide(
            eyebrow: "About you",
            title: "What do you weigh now?",
            detail: "This initializes your calorie estimate. Repeated weigh-ins will make it much more accurate."
        ) {
            largeNumberField(value: $manualProfileWeightPounds, placeholder: "170", suffix: "lb", field: .weight)
        }
    }

    private var manualBMRSlide: some View {
        manualQuestionSlide(
            eyebrow: "Direct setup",
            title: "What is your BMR?",
            detail: "Enter a measured or trusted resting-energy value. You can switch to body details later."
        ) {
            largeNumberField(value: $manualBMRCalories, placeholder: "1800", suffix: "cal/day", field: .bmr)
        }
    }

    private func manualQuestionSlide<Content: View>(
        eyebrow: String,
        title: String,
        detail: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            slideHeading(eyebrow: eyebrow, title: title, detail: detail)
            content()
        }
    }

    private func largeNumberField(
        value: Binding<Int>,
        placeholder: String,
        suffix: String,
        field: ManualProfileField
    ) -> some View {
        let textValue = Binding<String>(
            get: { value.wrappedValue == 0 ? "" : String(value.wrappedValue) },
            set: { newValue in
                value.wrappedValue = Int(newValue.filter(\.isNumber)) ?? 0
            }
        )
        return VStack(spacing: 10) {
            TextField(placeholder, text: textValue)
                .keyboardType(.numberPad)
                .focused($focusedField, equals: field)
                .font(.system(size: 42, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .foregroundStyle(textPrimary)
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(AppTheme.contrast.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(focusedField == field ? accent : AppTheme.contrast.opacity(0.09), lineWidth: 1.5)
                        )
                )
            Text(suffix)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(textSecondary)
        }
    }

    private var deficitSlide: some View {
        return VStack(alignment: .leading, spacing: 16) {
            slideHeading(
                eyebrow: "Your calorie plan",
                title: caloriePlanningModeRaw == CaloriePlanningMode.weightGoal.rawValue
                    ? "Choose a weight goal"
                    : "Choose a calorie goal",
                detail: caloriePlanningModeRaw == CaloriePlanningMode.weightGoal.rawValue
                    ? "Set the weekly trend you want. Your calorie target becomes more personal as you log food and weight."
                    : "Set your calories directly from your daily burn."
            )

            HStack(spacing: 10) {
                ForEach(CaloriePlanningMode.allCases) { mode in
                    onboardingPlanningModeButton(mode)
                }
            }

            if caloriePlanningModeRaw == CaloriePlanningMode.weightGoal.rawValue {
                onboardingWeightGoalControls
            } else {
                Picker("Goal Type", selection: $goalTypeRaw) {
                    Text("Deficit").tag("deficit")
                    Text("Surplus").tag("surplus")
                    Text("Fixed").tag("fixed")
                }
                .pickerStyle(.segmented)

                if goalTypeRaw == "deficit" {
                    DeficitGoalEditor(
                        deficitCalories: $deficitCalories,
                        title: "Daily deficit",
                        subtitle: "Common moderate range: 250-500 cal",
                        helperText: "You can change this later in Profile.",
                        accent: accent
                    )
                } else if goalTypeRaw == "surplus" {
                    DeficitGoalEditor(
                        deficitCalories: $surplusCalories,
                        title: "Daily surplus",
                        subtitle: "Common moderate range: 200-500 cal",
                        helperText: "You can change this later in Profile.",
                        accent: accent
                    )
                } else {
                    DeficitGoalEditor(
                        deficitCalories: $fixedGoalCalories,
                        title: "Daily calorie goal",
                        subtitle: "Total calories to eat per day",
                        helperText: "You can change this later in Profile.",
                        accent: accent,
                        maxCalories: 6000
                    )
                }
            }
        }
    }

    private func onboardingPlanningModeButton(_ mode: CaloriePlanningMode) -> some View {
        let isSelected = caloriePlanningModeRaw == mode.rawValue
        return Button {
            caloriePlanningModeRaw = mode.rawValue
            Haptics.impact(.light)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: mode == .weightGoal ? "scalemass.fill" : "flame.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? accent : textSecondary)

                    Spacer(minLength: 4)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? accent : textSecondary.opacity(0.5))
                }

                Text(mode.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(textPrimary)

                Text(mode == .weightGoal ? "Set a weekly trend" : "Set calories directly")
                    .font(.caption)
                    .foregroundStyle(textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.10) : AppTheme.contrast.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(isSelected ? accent.opacity(0.7) : AppTheme.contrast.opacity(0.08), lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var onboardingWeightGoalControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !hasKnownReferenceWeight {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Current weight")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)

                    HStack {
                        TextField(
                            "170",
                            text: onboardingWeightTextBinding
                        )
                        .keyboardType(.numberPad)
                        .font(.title3.monospacedDigit().weight(.bold))
                        .foregroundStyle(textPrimary)

                        Text("lb")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(textSecondary)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(AppTheme.contrast.opacity(0.06))
                    )

                    Text("Needed to translate your weekly weight goal into a calorie target.")
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Change per week")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(textPrimary)

                signedWeightRateControl(
                    value: onboardingWeeklyPoundsBinding,
                    foreground: textPrimary,
                    secondary: textSecondary,
                    surface: AppTheme.contrast.opacity(0.06)
                )

                Text("Negative loses weight, 0 maintains, and positive gains weight. Range: −2.00 to +2.00 lb/week.")
                    .font(.caption)
                    .foregroundStyle(textSecondary)
            }

            if weightGoalState.estimateConfidence == .starting {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Typical activity")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(textSecondary)

                    Picker("Typical activity", selection: $weightGoalState.activityLevel) {
                        ForEach(TDEEActivityLevel.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    .tint(accent)
                }
                .pickerStyle(.menu)
            }

            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(weightGoalState.estimateConfidence == .starting ? "Starting estimate" : "Current learned estimate")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(textSecondary)
                    Text("\(onboardingStartingTDEE) cal/day")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(textPrimary)
                }
                Spacer()
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AppTheme.contrast.opacity(0.05))
            )

            Text("Log food and weigh in 3–4 times per week. The app will replace this starting estimate with your observed expenditure.")
                .font(.caption)
                .foregroundStyle(textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var onboardingReferenceWeight: Double {
        max(
            healthProfile.map { Double($0.weightPounds) }
                ?? weightGoalState.trendWeightPounds
                ?? (manualProfileWeightPounds > 0 ? Double(manualProfileWeightPounds) : nil)
                ?? 170,
            1
        )
    }

    private var hasKnownReferenceWeight: Bool {
        healthProfile != nil
            || weightGoalState.trendWeightPounds != nil
            || manualProfileWeightPounds > 0
    }

    private var onboardingWeightTextBinding: Binding<String> {
        Binding(
            get: { manualProfileWeightPounds == 0 ? "" : String(manualProfileWeightPounds) },
            set: { manualProfileWeightPounds = Int($0.filter(\.isNumber)) ?? 0 }
        )
    }

    private var onboardingWeeklyPoundsBinding: Binding<Double> {
        Binding(
            get: {
                let pounds = weightGoalState.weeklyChangePounds
                    ?? weightGoalState.weeklyRateFraction * onboardingReferenceWeight
                return abs(pounds) < 0.125 ? 0 : pounds
            },
            set: { pounds in
                let bounded = min(max(pounds, -2), 2)
                weightGoalState.weeklyChangePounds = bounded
                weightGoalState.weeklyRateFraction = bounded / onboardingReferenceWeight
            }
        )
    }

    private func signedWeightRateControl(
        value: Binding<Double>,
        foreground: Color,
        secondary: Color,
        surface: Color
    ) -> some View {
        HStack(spacing: 0) {
            quarterStepButton(systemName: "minus", value: value, direction: -1, foreground: foreground)

            Divider()
                .overlay(secondary.opacity(0.25))
                .padding(.vertical, 11)

            TextField("0.00", text: weeklyRateTextBinding(value: value))
            .keyboardType(.numbersAndPunctuation)
            .focused($focusedField, equals: .weeklyRate)
            .font(.title2.monospacedDigit().weight(.bold))
            .foregroundStyle(foreground)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)

            Text("lb/wk")
                .font(.caption.weight(.semibold))
                .foregroundStyle(secondary)

            Divider()
                .overlay(secondary.opacity(0.25))
                .padding(.vertical, 11)
                .padding(.leading, 10)

            quarterStepButton(systemName: "plus", value: value, direction: 1, foreground: foreground)
        }
        .frame(height: 56)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(accent.opacity(0.55), lineWidth: 1)
                )
        )
    }

    private func quarterStepButton(
        systemName: String,
        value: Binding<Double>,
        direction: Double,
        foreground: Color
    ) -> some View {
        Button {
            let scaled = value.wrappedValue * 4
            let isOnQuarter = abs(scaled.rounded() - scaled) < 0.0001
            let nextScaled = isOnQuarter
                ? scaled.rounded() + direction
                : scaled.rounded()
            value.wrappedValue = min(max(nextScaled / 4, -2), 2)
            weeklyRateText = formattedWeeklyRate(value.wrappedValue)
            Haptics.impact(.light)
        } label: {
            Image(systemName: systemName)
                .font(.headline.weight(.semibold))
                .foregroundStyle(foreground)
                .frame(width: 52, height: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(direction < 0 ? value.wrappedValue <= -2 : value.wrappedValue >= 2)
    }

    private func weeklyRateTextBinding(value: Binding<Double>) -> Binding<String> {
        Binding(
            get: {
                if focusedField == .weeklyRate {
                    return weeklyRateText
                }
                return formattedWeeklyRate(value.wrappedValue)
            },
            set: { text in
                weeklyRateText = text
                guard let parsed = Double(text), parsed.isFinite else { return }
                value.wrappedValue = min(max(parsed, -2), 2)
            }
        )
    }

    private func finishWeeklyRateEditing() {
        if let parsed = Double(weeklyRateText), parsed.isFinite {
            onboardingWeeklyPoundsBinding.wrappedValue = min(max(parsed, -2), 2)
        }
        weeklyRateText = formattedWeeklyRate(onboardingWeeklyPoundsBinding.wrappedValue)
    }

    private func formattedWeeklyRate(_ value: Double) -> String {
        String(format: value > 0 ? "+%.2f" : "%.2f", value)
    }

    private var onboardingStartingTDEE: Int {
        let bmr: Int
        if let profile = healthProfile?.bmrProfile, profile.isComplete {
            let kilograms = Double(profile.weightPounds) * 0.45359237
            let centimeters = Double(profile.heightFeet * 12 + profile.heightInches) * 2.54
            let constant = profile.sex == .male ? 5.0 : -161.0
            bmr = max(Int((10 * kilograms + 6.25 * centimeters - 5 * Double(profile.age) + constant).rounded()), 800)
        } else if manualProfileIsComplete {
            let profile = BMRProfile(
                age: manualProfileAge,
                sex: BMRSex(rawValue: manualProfileSexRaw) ?? .male,
                heightFeet: manualProfileHeightFeet,
                heightInches: manualProfileHeightInches,
                weightPounds: manualProfileWeightPounds
            )
            let kilograms = Double(profile.weightPounds) * 0.45359237
            let centimeters = Double(profile.heightFeet * 12 + profile.heightInches) * 2.54
            let constant = profile.sex == .male ? 5.0 : -161.0
            bmr = max(Int((10 * kilograms + 6.25 * centimeters - 5 * Double(profile.age) + constant).rounded()), 800)
        } else {
            bmr = max(manualBMRCalories, 800)
        }
        return Int(AdaptiveWeightGoalEngine.initialTDEE(
            bmrCalories: bmr,
            activityLevel: weightGoalState.activityLevel
        ).rounded())
    }

    private var manualProfileIsComplete: Bool {
        manualProfileAge > 0
            && manualProfileHeightFeet > 0
            && manualProfileHeightInches >= 0
            && manualProfileHeightInches < 12
            && manualProfileWeightPounds > 0
    }

    private var nutrientSlide: some View {
        VStack(alignment: .leading, spacing: 18) {
            slideHeading(
                eyebrow: "Final step",
                title: "Choose Nutrients to Track",
                detail: "Your selections determine which nutrient inputs, progress cards, and goals appear throughout the app."
            )

            Text("You can change this later in Settings. Deselect all to track calories only.")
                .font(.subheadline)
                .foregroundStyle(textSecondary)

            NutrientSelectionList(
                trackedNutrientKeys: $trackedNutrientKeys,
                availableNutrients: availableNutrients
            )
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if currentPage > 0 {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        currentPage = previousOnboardingPage
                    }
                } label: {
                    Text("Back")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(AppTheme.contrast.opacity(0.06))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            if currentPage != 1 {
                Button {
                    focusedField = nil
                    if currentPage == 8 {
                        onFinish()
                    } else {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            currentPage = nextOnboardingPage
                        }
                    }
                } label: {
                    Text(currentPage == 8 ? "Finish" : "Continue")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(canContinueCurrentPage ? accent : accent.opacity(0.35))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canContinueCurrentPage)
            }
        }
        .padding(.top, 18)
    }

    private var previousOnboardingPage: Int {
        switch currentPage {
        case 2: return 1
        case 6: return 1
        case 7:
            if energySetupRoute == "manual" || energySetupRoute == "healthFallback" { return 5 }
            if energySetupRoute == "bmr" { return 6 }
            return 1
        default: return max(currentPage - 1, 0)
        }
    }

    private var nextOnboardingPage: Int {
        switch currentPage {
        case 0: return 1
        case 2: return 3
        case 3: return 4
        case 4: return 5
        case 5, 6: return 7
        case 7: return 8
        default: return min(currentPage + 1, 8)
        }
    }

    private var canContinueCurrentPage: Bool {
        switch currentPage {
        case 2: return (13...100).contains(manualProfileAge)
        case 3: return BMRSex(rawValue: manualProfileSexRaw) != nil
        case 4:
            return (3...8).contains(manualProfileHeightFeet)
                && (0...11).contains(manualProfileHeightInches)
        case 5: return (60...700).contains(manualProfileWeightPounds)
        case 6: return (800...4000).contains(manualBMRCalories)
        case 7:
            return caloriePlanningModeRaw != CaloriePlanningMode.weightGoal.rawValue
                || hasKnownReferenceWeight
        default: return true
        }
    }

    private var healthFallbackText: String {
        switch healthAuthorizationState {
        case .connected:
            return "Health is connected."
        case .unavailable:
            return "Health data is not available on this device. You can continue with a manual BMR."
        case .notConnected:
            if hasRequestedHealthAccess {
                return "If you skipped or denied access, onboarding can still continue. You can keep using manual BMR or connect Health later from Profile."
            }
            return "Health is optional. If you skip it now, the app uses your manual BMR."
        }
    }

    private func welcomeFeatureCard(icon: String, title: String, detail: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(tint)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(textPrimary)

                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(textSecondary)
            }

            Spacer(minLength: 0)
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AppTheme.contrast.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(AppTheme.contrast.opacity(0.06), lineWidth: 1)
        )
    }

    private func slideHeading(eyebrow: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(eyebrow)
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)

            Text(title)
                .font(.system(size: 30, weight: .bold, design: .default))
                .foregroundStyle(textPrimary)

            Text(detail)
                .font(.subheadline)
                .foregroundStyle(textSecondary)
        }
    }

    private func statusBadge(title: String, isConnected: Bool) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(isConnected ? Color(red: 0.46, green: 0.90, blue: 0.60) : .white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Capsule(style: .continuous)
                    .fill(isConnected ? Color(red: 0.13, green: 0.28, blue: 0.18) : AppTheme.contrast.opacity(0.08))
            )
    }

    private func healthValueChip(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)

            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppTheme.contrast.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AppTheme.contrast.opacity(0.05), lineWidth: 1)
        )
    }

    private func ensureNutrientGoalsExist() {
        for key in trackedNutrientKeys {
            if nutrientGoals[key] == nil {
                nutrientGoals[key] = NutrientCatalog.definition(for: key).defaultGoal
            }
        }
    }
}
