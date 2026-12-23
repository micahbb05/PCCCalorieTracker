import HealthKit
import SwiftUI

/// Setup in three steps: body details, goal, nutrients. The header shows the calories they work out to.
struct CanopySetup {
    enum Step: Hashable { case goal, nutrients }

    /// Where the numbers for calories burned at rest come from. Nil until someone chooses.
    enum Source { case health, details, measured }

    var path: [Step] = []
    var source: Source?
    var body = CanopyBodyDetails()
    /// What Apple Health filled in, which isn't asked for again.
    var fromHealth: Set<CanopyBodyDetails.Field> = []
    var restingCalories = 1800
    var isConnecting = false
    var hasStarted = false
}

/// Body details as they are typed in. They are saved only once complete.
struct CanopyBodyDetails: Equatable {
    enum Field: CaseIterable { case age, sex, height, weight }

    var age = 0
    var sex: BMRSex?
    var feet = 0
    var inches = 0
    var weight = 0

    func isValid(_ field: Field) -> Bool {
        switch field {
        case .age: (13...100).contains(age)
        case .sex: sex != nil
        case .height: (3...8).contains(feet) && (0...11).contains(inches)
        case .weight: (60...700).contains(weight)
        }
    }

    var profile: BMRProfile? {
        guard Field.allCases.allSatisfy(isValid), let sex else { return nil }
        return BMRProfile(age: age, sex: sex, heightFeet: feet, heightInches: inches, weightPounds: weight)
    }

    /// Takes the usable values and returns which they were. Anything else stays as it was.
    mutating func fill(age: Int?, sex: BMRSex?, heightInches: Int?, weightPounds: Int?) -> Set<Field> {
        var new = self
        if let age { new.age = age }
        if let sex { new.sex = sex }
        if let heightInches { (new.feet, new.inches) = (heightInches / 12, heightInches % 12) }
        if let weightPounds { new.weight = weightPounds }

        var filled: Set<Field> = []
        if age != nil, new.isValid(.age) { self.age = new.age; filled.insert(.age) }
        if sex != nil { self.sex = new.sex; filled.insert(.sex) }
        if heightInches != nil, new.isValid(.height) { (feet, inches) = (new.feet, new.inches); filled.insert(.height) }
        if weightPounds != nil, new.isValid(.weight) { weight = new.weight; filled.insert(.weight) }
        return filled
    }
}

/// Feet and inches on one row.
private struct CanopyHeightRow: View {
    @Binding var feet: Int
    @Binding var inches: Int
    @FocusState private var isTypingFeet: Bool
    @FocusState private var isTypingInches: Bool

    var body: some View {
        LabeledContent("Height") {
            HStack(spacing: 4) {
                CanopyNumberField(title: "Height, feet", unit: "ft", value: $feet, isTyping: $isTypingFeet)
                CanopyNumberField(title: "Height, inches", unit: "in", value: $inches, isTyping: $isTypingInches)
                    .frame(width: 76)
            }
        }
        .contentShape(.rect)
        .onTapGesture { isTypingFeet = true }
        // No height starts with two digits of feet, so move straight on.
        .onChange(of: feet) { if isTypingFeet, (3...8).contains(feet) { isTypingInches = true } }
    }
}

extension ContentView {

    var canopyOnboarding: some View {
        NavigationStack(path: $canopy.setup.path) {
            AnyView(canopySetupBody)
                .navigationDestination(for: CanopySetup.Step.self) { step in
                    switch step {
                    case .goal: AnyView(canopySetupGoal)
                    case .nutrients: AnyView(canopySetupNutrients)
                    }
                }
        }
        .tint(Canopy.accent)
        .onAppear(perform: startCanopySetup)
    }

    // MARK: - Your details

    private var canopySetupBody: some View {
        CanopyScreen(title: "Your details") {
            if canopy.setup.source == nil {
                VStack(spacing: 8) {
                    Text("Your daily calories, worked out for you")
                        .font(.title.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("It takes a few details about you.")
                        .foregroundStyle(Canopy.headSecondary)
                }
                .multilineTextAlignment(.center)
                .padding(.vertical, 28)
            } else {
                CanopyGauge(progress: 1 / 3, value: canopySetupRestingCalories, caption: "calories burned at rest", detail: nil)
            }
        } rows: {
            switch canopy.setup.source {
            case nil: canopySetupStart
            case .measured:
                CanopySectionTitle(title: "Measured calories at rest")
                CanopyStepperRow(title: "Each day", unit: "cal", value: $canopy.setup.restingCalories, range: 800...4000, step: 50)
                Button("Use my body details instead") { Haptics.impact(.light); canopy.setup.source = .details }
                    .foregroundStyle(Canopy.accent)
                    .listRowSeparator(.hidden)
            case .health, .details: canopySetupDetails
            }
        }
        .canopyKeyboardDone()
        .safeAreaBar(edge: .bottom) {
            if canopy.setup.source == nil {
                VStack(spacing: 4) {
                    CanopyMainButton(title: "Use Apple Health") { Task { await connectCanopyHealth() } }
                        .disabled(canopy.setup.isConnecting)
                    Button("Enter my details") { Haptics.impact(.light); withAnimation { canopy.setup.source = .details } }
                        .fontWeight(.medium)
                        .padding(.bottom, 8)
                }
            } else {
                CanopyMainButton(title: "Continue") {
                    saveCanopyBody()
                    canopy.setup.path = [.goal]
                }
                .disabled(canopySetupRestingCalories == nil)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Skip") {
                Haptics.impact(.light)
                skipOnboarding()
                canopy.setup = CanopySetup()
            } }
        }
    }

    @ViewBuilder
    private var canopySetupStart: some View {
        CanopySectionTitle(title: "From Apple Health")
        CanopyRow("Age, height and weight", subtitle: "Sets how much you burn at rest", symbol: "person")
        CanopyRow("Steps and workouts", subtitle: "Counts what you burn moving", symbol: "figure.run")
        CanopyRow("Weigh-ins", subtitle: "Keeps your goal matched to your progress", symbol: "scalemass")
            .listRowSeparator(.hidden, edges: .bottom)
    }

    @ViewBuilder
    private var canopySetupDetails: some View {
        let setup = canopy.setup
        let missing = CanopyBodyDetails.Field.allCases.filter { !setup.fromHealth.contains($0) }
        if !missing.isEmpty {
            CanopySectionTitle(title: setup.fromHealth.isEmpty ? "About you" : "Still needed")
            ForEach(missing, id: \.self) { canopySetupField($0) }
        }
        if !setup.fromHealth.isEmpty {
            CanopySectionTitle(title: "From Apple Health")
            ForEach(CanopyBodyDetails.Field.allCases.filter(setup.fromHealth.contains), id: \.self) { field in
                switch field {
                case .age: LabeledContent("Age", value: "\(setup.body.age)")
                case .sex: LabeledContent("Sex", value: setup.body.sex?.title ?? "")
                case .height: LabeledContent("Height", value: "\(setup.body.feet) ft \(setup.body.inches) in")
                case .weight: LabeledContent("Weight", value: "\(setup.body.weight) lb")
                }
            }
            Button("Change these") {
                Haptics.impact(.light)
                withAnimation {
                    canopy.setup.fromHealth = []
                    canopy.setup.source = .details
                }
            }
            .foregroundStyle(Canopy.accent)
            .listRowSeparator(.hidden)
        } else {
            if setup.source == .health {
                Text("Apple Health didn't share your body details, so add them here. You can allow access later in the Health app.")
                    .font(.footnote)
                    .foregroundStyle(Canopy.secondary)
                    .listRowSeparator(.hidden)
            }
            Button("I know my measured calories at rest") { Haptics.impact(.light); withAnimation { canopy.setup.source = .measured } }
                .foregroundStyle(Canopy.accent)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private func canopySetupField(_ field: CanopyBodyDetails.Field) -> some View {
        switch field {
        case .age:
            CanopyNumberRow(title: "Age", unit: "yr", value: $canopy.setup.body.age)
        case .sex:
            LabeledContent("Sex") {
                Picker("Sex", selection: $canopy.setup.body.sex) {
                    ForEach(BMRSex.allCases) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 190)
                .sensoryFeedback(.selection, trigger: canopy.setup.body.sex)
            }
        case .height:
            CanopyHeightRow(feet: $canopy.setup.body.feet, inches: $canopy.setup.body.inches)
        case .weight:
            CanopyNumberRow(title: "Weight", unit: "lb", value: $canopy.setup.body.weight)
        }
    }

    private var canopySetupRestingCalories: Int? {
        canopy.setup.source == .measured
            ? canopy.setup.restingCalories
            : CalorieModelEngine.bmr(for: canopy.setup.body.profile)
    }

    // MARK: - Your goal

    private var canopySetupGoal: some View {
        CanopyScreen(title: "Your goal") {
            CanopyGauge(
                progress: 2 / 3,
                value: caloriePlanningMode == .weightGoal ? adaptiveWeightGoalCalories : displayedCalorieGoal,
                caption: caloriePlanningMode == .weightGoal ? "calories a day" : "calories today",
                detail: nil
            )
        } rows: {
            CanopySectionTitle(title: "What would you like to do?")
            if caloriePlanningMode == .weightGoal {
                canopySetupWeightGoal
            } else {
                Picker("Goal", selection: $goalTypeRaw) {
                    ForEach(GoalType.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                switch goalType {
                case .deficit:
                    CanopyStepperRow(title: "Eat below burned by", unit: "cal", value: $storedDeficitCalories, range: 0...2500, step: 50)
                case .surplus:
                    CanopyStepperRow(title: "Eat above burned by", unit: "cal", value: $storedSurplusCalories, range: 0...2500, step: 50)
                case .fixed:
                    CanopyStepperRow(title: "Calories each day", unit: "cal", value: $storedFixedGoalCalories, range: 1...6000, step: 50)
                }
            }
            Button(caloriePlanningMode == .weightGoal ? "Set calories myself" : "Plan by weight instead") {
                Haptics.impact(.light)
                withAnimation {
                    caloriePlanningModeRaw = (caloriePlanningMode == .weightGoal ? CaloriePlanningMode.calorieBased : .weightGoal).rawValue
                }
            }
            .foregroundStyle(Canopy.accent)
            .listRowSeparator(.hidden)
        }
        .canopyKeyboardDone()
        .sensoryFeedback(.selection, trigger: goalTypeRaw)
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: "Continue") {
                normalizeTrackingState()
                canopy.setup.path = [.goal, .nutrients]
            }
        }
    }

    @ViewBuilder
    private var canopySetupWeightGoal: some View {
        let change = canopySetupWeeklyChange
        let direction = change < 0 ? -1 : (change > 0 ? 1 : 0)
        Picker("Weight goal", selection: Binding(
            get: { direction },
            set: { setCanopySetupChange(Double($0) * (change == 0 ? 1 : abs(change))) }
        )) {
            Text("Lose weight").tag(-1)
            Text("Maintain").tag(0)
            Text("Gain weight").tag(1)
        }
        .pickerStyle(.segmented)
        .listRowSeparator(.hidden)
        .sensoryFeedback(.selection, trigger: change)
        if direction != 0 {
            Stepper(value: Binding(
                get: { abs(change) },
                set: { setCanopySetupChange(Double(direction) * min(max(($0 * 4).rounded() / 4, 0.25), 2)) }
            ), in: 0.25...2, step: 0.25) {
                LabeledContent("How fast", value: "\(abs(change).formatted(.number.precision(.fractionLength(0...2)))) lb a week")
            }
        }
        if weightGoalState.estimateConfidence == .starting {
            Picker("Activity", selection: Binding(
                get: { weightGoalState.activityLevel },
                set: { level in
                    weightGoalState.activityLevel = level
                    // Worked out again from the new level.
                    weightGoalState.estimatedTDEECalories = nil
                }
            )) {
                ForEach(TDEEActivityLevel.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            Text("\(weightGoalState.activityLevel.detail). This is a starting point; it adjusts as you log food and weigh in.")
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
                .listRowSeparator(.hidden)
        }
    }

    private var canopySetupReferenceWeight: Double {
        max(weightGoalState.trendWeightPounds ?? effectiveHealthProfile.map { Double($0.weightPounds) } ?? 170, 1)
    }

    private var canopySetupWeeklyChange: Double {
        let pounds = resolvedWeeklyWeightGoalPounds(referenceWeight: canopySetupReferenceWeight)
        return abs(pounds) < 0.005 ? 0 : pounds
    }

    private func setCanopySetupChange(_ pounds: Double) {
        weightGoalState.weeklyChangePounds = pounds
        weightGoalState.weeklyRateFraction = pounds / canopySetupReferenceWeight
    }

    // MARK: - Nutrients

    private var canopySetupNutrients: some View {
        CanopyScreen(title: "Nutrients") {
            CanopyGauge(
                progress: 1,
                value: trackedNutrientKeys.count,
                caption: trackedNutrientKeys.count == 1 ? "nutrient tracked" : "nutrients tracked",
                detail: "Alongside your calories"
            )
        } rows: {
            CanopySectionTitle(title: "What else would you like to track?")
            ForEach(availableNutrients) { nutrient in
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
                        Text(nutrient.name).foregroundStyle(Canopy.ink)
                        Spacer()
                        Image(systemName: isTracked ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isTracked ? Canopy.accent : Canopy.line)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isTracked ? .isSelected : [])
            }
        }
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: "Start tracking") {
                for key in trackedNutrientKeys where nutrientGoals[key] == nil {
                    nutrientGoals[key] = NutrientCatalog.definition(for: key).defaultGoal
                }
                Haptics.notification(.success)
                completeOnboarding()
                canopy.setup = CanopySetup()
            }
        }
    }

    // MARK: - Steps

    /// Picks up what is already known, so replaying setup changes nothing by itself.
    private func startCanopySetup() {
        guard !canopy.setup.hasStarted else { return }
        var setup = CanopySetup()
        setup.hasStarted = true
        setup.restingCalories = min(max(storedManualBMRCalories, 800), 4000)
        let typed = manualBodyProfile
        if typed.isComplete {
            _ = setup.body.fill(
                age: typed.age, sex: typed.sex, heightInches: typed.heightFeet * 12 + typed.heightInches, weightPounds: typed.weightPounds
            )
        }
        switch bmrSource {
        case .bodyDetails: setup.source = typed.isComplete ? .details : nil
        case .manual: setup.source = .measured
        case .automatic:
            if let known = effectiveHealthProfile {
                setup.fromHealth = setup.body.fill(
                    age: known.age, sex: known.sex, heightInches: known.heightFeet * 12 + known.heightInches, weightPounds: known.weightPounds
                )
                setup.source = .health
            }
        }
        canopy.setup = setup
    }

    private func connectCanopyHealth() async {
        canopy.setup.isConnecting = true
        await requestUnifiedHealthAccessAndRefresh()
        let known = await HealthKitReader.bodyDetails(store: HKHealthStore())
        withAnimation {
            canopy.setup.fromHealth = canopy.setup.body.fill(
                age: known.age, sex: known.sex, heightInches: known.heightInches, weightPounds: known.weightPounds
            )
            canopy.setup.source = .health
            canopy.setup.isConnecting = false
        }
    }

    private func saveCanopyBody() {
        let restingBefore = resolvedBMRCalories
        if canopy.setup.source == .measured {
            storedManualBMRCalories = canopy.setup.restingCalories
            bmrSourceRaw = BMRSource.manual.rawValue
        } else if canopy.setup.source == .health, canopy.setup.fromHealth.count == CanopyBodyDetails.Field.allCases.count {
            bmrSourceRaw = BMRSource.automatic.rawValue
        } else if let profile = canopy.setup.body.profile {
            storedManualProfileAge = profile.age
            storedManualProfileSexRaw = profile.sex.rawValue
            storedManualProfileHeightFeet = profile.heightFeet
            storedManualProfileHeightInches = profile.heightInches
            storedManualProfileWeightPounds = profile.weightPounds
            bmrSourceRaw = BMRSource.bodyDetails.rawValue
        }
        // A starting estimate comes from these details. One learned from logging is kept.
        guard weightGoalState.estimateConfidence == .starting else { return }
        if resolvedBMRCalories != restingBefore || weightGoalState.lastEvaluationDate == nil {
            weightGoalState.estimatedTDEECalories = nil
        }
        if healthWeighIns.isEmpty, canopy.setup.source != .measured {
            weightGoalState.trendWeightPounds = Double(canopy.setup.body.weight)
        }
    }
}
