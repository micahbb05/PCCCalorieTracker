import HealthKit
import SwiftUI

/// Setup in six steps: body details, goal, nutrients, color, PCC menu, sharing. The header shows the calories they work out to.
struct CanopySetup {
    enum Step: Hashable { case details, goal, nutrients, color, menu, sharing, review }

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
    /// Setup was opened again from Settings, so it was already finished once.
    var isReplay = false
    /// Continue was tapped before every detail was usable.
    var showsMissingDetails = false
    /// Nutrients that had a goal when setup opened.
    var savedGoals: Set<String> = []
    /// Nutrients whose goal was changed in setup.
    var editedGoals: Set<String> = []
    var editingGoal: NutrientDefinition?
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

    /// What still has to be entered or corrected, in a sentence. Nil once every detail is usable.
    var problem: String? {
        let empty = Field.allCases.filter(isEmpty)
        if !empty.isEmpty {
            let names = empty.map { field in
                switch field {
                case .age: "age"
                case .sex: "sex"
                case .height: "height"
                case .weight: "weight"
                }
            }
            return "Add your \(names.formatted(.list(type: .and))) to continue."
        }
        switch Field.allCases.first(where: { !isValid($0) }) {
        case .age: return "Age needs to be from 13 to 100."
        case .height: return "Height needs to be from 3 to 8 feet, with inches from 0 to 11."
        case .weight: return "Weight needs to be from 60 to 700 pounds."
        case .sex, nil: return nil
        }
    }

    private func isEmpty(_ field: Field) -> Bool {
        switch field {
        case .age: age == 0
        case .sex: sex == nil
        case .height: feet == 0
        case .weight: weight == 0
        }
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

/// The app's name in the setup bar.
struct CanopySetupTitle: View {
    var body: some View {
        Text("Calorie Tracker").font(.title3.bold())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            // The bar offers too little room and would cut it short.
            .fixedSize()
    }
}

/// iOS shows an alert whenever the app icon changes, so it waits until these pages are gone.
private struct CanopyIconWaits: ViewModifier {
    let change: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { AppIconManager.isInSetup = true }
            .onDisappear {
                AppIconManager.isInSetup = false
                change()
            }
    }
}

private struct CanopySexRow: View {
    @Binding var sex: BMRSex?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LabeledContent("Sex") {
            if typeSize.isAccessibilitySize {
                Picker("Sex", selection: $sex) {
                    if sex == nil { Text("Choose").tag(BMRSex?.none) }
                    choices
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .tint(Canopy.arc)
            } else {
                Picker("Sex", selection: $sex) { choices }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 190)
            }
        }
        .sensoryFeedback(.selection, trigger: sex)
    }

    private var choices: some View {
        ForEach(BMRSex.allCases) { Text($0.title).tag(Optional($0)) }
    }
}

/// Feet and inches on one row.
private struct CanopyHeightRow: View {
    @Binding var feet: Int
    @Binding var inches: Int
    @FocusState private var isTypingFeet: Bool
    @FocusState private var isTypingInches: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LabeledContent("Height") {
            CanopyStackingRow(spacing: 4, stackedAlignment: .trailing) {
                CanopyNumberField(title: "Height, feet", unit: "ft", value: $feet, focus: $isTypingFeet, field: true)
                CanopyNumberField(title: "Height, inches", unit: "in", value: $inches, focus: $isTypingInches, field: true)
                    .frame(width: typeSize.isAccessibilitySize ? nil : 76)
            }
        }
        .contentShape(.rect)
        .onTapGesture { isTypingFeet = true }
        // No height starts with two digits of feet, so move straight on.
        .onChange(of: feet) { if isTypingFeet, (3...8).contains(feet) { isTypingInches = true } }
    }
}

private struct CanopyActivityRow: View {
    @Binding var level: TDEEActivityLevel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        CanopyStackingRow {
            Text("Activity").accessibilityHidden(true)
            CanopyRowSpacer()
            Picker("Activity", selection: $level) {
                ForEach(TDEEActivityLevel.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            // The menu otherwise takes less width than its longest choices need, and wraps them.
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
        }
    }
}

extension ContentView {

    var canopyOnboarding: some View {
        NavigationStack(path: $canopy.setup.path) {
            AnyView(alpineWelcome)
                .navigationDestination(for: CanopySetup.Step.self) { step in
                    switch step {
                    case .details: AnyView(canopySetupBody)
                    case .goal: AnyView(canopySetupGoal)
                    case .nutrients: AnyView(canopySetupNutrients.toolbar { canopySetupSkip(from: .nutrients) })
                    case .color:
                        AnyView(CanopyColorPage(progress: .init(step: 4)) { continueCanopySetup(from: .color, to: .menu) }
                            .toolbar { canopySetupSkip(from: .color) })
                    case .menu:
                        AnyView(CanopyMenuQuestion(progress: .init(step: 5), isReturning: false) {
                            continueCanopySetup(from: .menu, to: .sharing)
                        }
                        .toolbar { canopySetupSkip(from: .menu) })
                    case .sharing:
                        AnyView(CanopySharingQuestion(progress: .init(step: 6)) { _ in
                            continueCanopySetup(from: .sharing, to: .review)
                        }
                        .toolbar { canopySetupSkip(from: .sharing) })
                    case .review: AnyView(alpineReview)
                    }
                }
        }
        .canopyAlwaysDark()
        .tint(Canopy.arc)
        .onAppear(perform: startCanopySetup)
        .modifier(CanopyIconWaits { AppIconManager.apply(selectedAppIconChoice, themeRaw: appThemeStyleRaw) })
    }

    var canopyWhatsNew: some View {
        CanopyWhatsNew {
            CanopyWhatsNew.markSeen()
            canopy.isShowingWhatsNew = false
        }
        .modifier(CanopyIconWaits { AppIconManager.apply(selectedAppIconChoice, themeRaw: appThemeStyleRaw) })
    }

    /// Only from the page in front, so a second quick tap doesn't open the next one twice.
    private func continueCanopySetup(from step: CanopySetup.Step, to next: CanopySetup.Step) {
        guard canopy.setup.path.last == step else { return }
        canopy.setup.path.append(next)
    }

    /// The calorie goal needs the first two steps, so only the ones after them can be skipped.
    private func canopySetupSkip(from step: CanopySetup.Step) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Skip") { continueCanopySetup(from: step, to: .review) }
                .accessibilityHint("Skips the rest of setup")
        }
    }

    private var alpineWelcome: some View {
        AlpineWelcome()
        .background(Canopy.head.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                CanopySetupTitle()
            }.sharedBackgroundVisibility(.hidden)
            // Opened again from Settings, there is already a goal to go back to.
            if canopy.setup.isReplay {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Skip") { skipOnboarding() }
                }
            }
        }
        .alpineBar {
            VStack(spacing: 0) {
                if canopy.setup.source != nil {
                    AlpineAction(title: "Continue") { canopy.setup.path = [.details] }
                } else {
                    AlpineAction(title: canopy.setup.isConnecting ? "Connecting…" : "Use Apple Health", symbol: "heart.fill") {
                        canopy.setup.isConnecting = true
                        Task { await connectCanopyHealth() }
                    }
                }
                Button(canopy.setup.source == nil ? "Enter details manually" : "Choose a different source") {
                    if canopy.setup.source == nil {
                        canopy.setup.source = .details
                        canopy.setup.path = [.details]
                    } else {
                        canopy.setup.fromHealth = []
                        canopy.setup.source = nil
                    }
                }
                .frame(minHeight: 44)
                .foregroundStyle(.white)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            // The button is 360 wide on an iPad.
            .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 404 : .infinity)
            .padding(.bottom, 10)
        }
        .disabled(canopy.setup.isConnecting)
    }

    private var canopySetupBody: some View {
        AlpinePage(progress: .init(step: 1), title: "About you", detail: canopy.setup.source == .measured
                          ? "Enter the calories you burn at rest from your own test."
                          : "We use these details to estimate how many calories you burn at rest.") {
            if canopy.setup.source == .measured {
                AlpineAmount(title: "Measured calories at rest", value: $canopy.setup.restingCalories, range: 800...4000)
                Button { canopy.setup.source = .details } label: {
                    Text("Use my body details instead").multilineTextAlignment(.leading)
                }
            } else {
                canopySetupDetails
                if let calories = canopySetupRestingCalories {
                    Text("\(calories) calories burned at rest")
                        .font(.subheadline).foregroundStyle(Canopy.headSecondary)
                }
            }
        }
        .alpineBar {
            if canopy.setup.showsMissingDetails, canopySetupRestingCalories == nil, let problem = canopy.setup.body.problem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(Canopy.arcOverGoal)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
            }
            AlpineAction(title: "Continue") {
                guard canopySetupRestingCalories != nil else {
                    dismissKeyboard()
                    canopy.setup.showsMissingDetails = true
                    if let problem = canopy.setup.body.problem {
                        AccessibilityNotification.Announcement(problem).post()
                    }
                    return
                }
                canopy.setup.showsMissingDetails = false
                saveCanopyBody()
                canopy.setup.path = [.details, .goal]
            }
        }
    }

    @ViewBuilder
    private var canopySetupDetails: some View {
        let setup = canopy.setup
        let missing = CanopyBodyDetails.Field.allCases.filter { !setup.fromHealth.contains($0) }
        if !missing.isEmpty {
            if !setup.fromHealth.isEmpty { CanopySectionTitle(title: "Still needed") }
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
            .foregroundStyle(Canopy.arc)
            .listRowSeparator(.hidden)
        } else {
            if setup.source == .health {
                Text("Apple Health didn't share your body details, so add them here. You can allow access later in the Health app.")
                    .font(.footnote)
                    .foregroundStyle(Canopy.headSecondary)
                    .listRowSeparator(.hidden)
            }
            Button { Haptics.impact(.light); withAnimation { canopy.setup.source = .measured } } label: {
                Text("I know my measured calories at rest").multilineTextAlignment(.leading)
            }
                .foregroundStyle(Canopy.arc)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private func canopySetupField(_ field: CanopyBodyDetails.Field) -> some View {
        switch field {
        case .age:
            CanopyNumberRow(title: "Age", unit: "yr", value: $canopy.setup.body.age)
        case .sex:
            CanopySexRow(sex: $canopy.setup.body.sex)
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
        let weight = caloriePlanningMode == .weightGoal
        return AlpinePage(progress: .init(step: 2), title: "Your daily goal", detail: weight
                          ? "Choose your weekly pace and usual activity."
                          : goalType == .fixed ? "Keep the same calorie target every day." : "Your target adjusts with the calories you burn.") {
            if weight {
                canopySetupWeightGoal
            } else {
                Picker("Goal", selection: $goalTypeRaw) {
                    ForEach(GoalType.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .canopySegmented()
                .sensoryFeedback(.selection, trigger: goalTypeRaw)
                switch goalType {
                case .deficit: AlpineAmount(title: "Daily deficit", value: $storedDeficitCalories)
                case .surplus: AlpineAmount(title: "Daily surplus", value: $storedSurplusCalories)
                case .fixed: AlpineAmount(title: "Daily intake", value: $storedFixedGoalCalories, range: 800...6000)
                }
                if goalType != .fixed {
                    Toggle("Different goal on some days", isOn: $useWeekendDeficit)
                    if useWeekendDeficit {
                        CanopyWeekdayPicker(days: $differentGoalDays) { withAnimation(.snappy) { useWeekendDeficit = false } }
                        CanopyNumberRow(
                            title: goalType == .surplus ? "Surplus on these days" : "Deficit on these days", unit: "cal",
                            value: Binding(get: { storedWeekendDeficitCalories }, set: { storedWeekendDeficitCalories = min($0, 2500) })
                        )
                    }
                }
            }
            alpineTarget
            if !weight, goalType != .fixed, healthKitService.authorizationState == .notConnected {
                Button("Connect Apple Health to count activity") { Task { await requestUnifiedHealthAccessAndRefresh() } }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            Button(weight ? "Set calories myself" : "Plan by weight instead") {
                Haptics.impact(.light)
                caloriePlanningModeRaw = (weight ? CaloriePlanningMode.calorieBased : .weightGoal).rawValue
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .alpineBar {
            AlpineAction(title: "Continue") {
                normalizeTrackingState()
                canopy.setup.path = [.details, .goal, .nutrients]
            }
        }
    }

    private var alpineTarget: some View {
        let weight = caloriePlanningMode == .weightGoal
        let target = weight ? adaptiveWeightGoalCalories : displayedCalorieGoal
        return VStack(spacing: 6) {
            Text(weight ? "Daily target" : "Today’s target")
                .font(.subheadline).foregroundStyle(Canopy.headSecondary)
            if let target {
                Text("\(target) cal").font(.title.bold()).monospacedDigit()
                    .contentTransition(.numericText())
                if !weight && goalType != .fixed {
                    Text("\(burnedCaloriesToday) calories burned")
                        .font(.footnote).foregroundStyle(Canopy.headSecondary)
                }
            } else {
                Text("Syncing activity…")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 22))
    }

    @ViewBuilder
    private var canopySetupWeightGoal: some View {
        let change = canopySetupWeeklyChange
        let direction = change < 0 ? -1 : (change > 0 ? 1 : 0)
        Picker("Weight goal", selection: Binding(
            get: { direction },
            set: { setCanopySetupChange(Double($0) * (change == 0 ? ($0 > 0 ? 0.5 : 1) : abs(change))) }
        )) {
            Text("Lose").tag(-1)
            Text("Maintain").tag(0)
            Text("Gain").tag(1)
        }
        .canopySegmented()
        .listRowSeparator(.hidden)
        .sensoryFeedback(.selection, trigger: change)
        if direction != 0 {
            let pace = "\(abs(change).formatted(.number.precision(.fractionLength(0...2)))) lb a week"
            CanopyStackingRow(spacing: 12) {
                Text("How fast").accessibilityHidden(true)
                CanopyRowSpacer()
                Text(pace).foregroundStyle(Canopy.headSecondary).monospacedDigit().accessibilityHidden(true)
                Stepper("How fast", value: Binding(
                    get: { abs(change) },
                    set: { setCanopySetupChange(Double(direction) * min(max(($0 * 4).rounded() / 4, 0.25), 2)) }
                ), in: 0.25...2, step: 0.25)
                .labelsHidden()
                .accessibilityValue(pace)
            }
        }
        if weightGoalState.estimateConfidence == .starting {
            CanopyActivityRow(level: Binding(
                get: { weightGoalState.activityLevel },
                set: { level in
                    weightGoalState.activityLevel = level
                    // Worked out again from the new level.
                    weightGoalState.estimatedTDEECalories = nil
                }
            ))
            Text("\(weightGoalState.activityLevel.detail). This is a starting point; it adjusts as you log food and weigh in.")
                .font(.footnote)
                .foregroundStyle(Canopy.headSecondary)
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
        let suggested = canopySetupMacros
        return AlpinePage(progress: .init(step: 3), title: "What matters to you?", detail: "Choose what to track alongside calories. You can change this anytime.") {
            VStack(alignment: .leading, spacing: 0) {
                CanopyNutrientChoices(
                    nutrients: availableNutrients, trackedKeys: $trackedNutrientKeys, isSetup: true,
                    goal: { canopySetupGoal(for: $0.key, suggested: suggested) },
                    onEditGoal: { canopy.setup.editingGoal = $0 }
                )
            }
        }
        .canopySheet(item: $canopy.setup.editingGoal) { AnyView(canopySetupGoalSheet($0)) }
        .alpineBar {
            AlpineAction(title: "Continue") { continueCanopySetup(from: .nutrients, to: .color) }
        }
    }

    // MARK: - Suggested goals

    /// For a usual day. Today's own goal can still be low in the morning, when it follows calories burned.
    private var canopySetupMacros: SuggestedMacros {
        let plan = weightGoalPlan
        let calories: Int
        let aim: SuggestedMacros.Aim
        if caloriePlanningMode == .weightGoal {
            calories = plan.calories
            aim = switch plan.goalType {
            case .deficit: .lose
            case .surplus: .gain
            case .fixed: .maintain
            }
        } else {
            calories = switch goalType {
            case .deficit: max(plan.tdee - storedDeficitCalories, 800)
            case .surplus: plan.tdee + storedSurplusCalories
            case .fixed: storedFixedGoalCalories
            }
            // Within a tenth of what a usual day burns is about maintaining.
            let share = Double(calories) / Double(plan.tdee)
            aim = share < 0.9 ? .lose : share > 1.1 ? .gain : .maintain
        }
        let isVeryActive = caloriePlanningMode == .weightGoal
            && [.veryActive, .extremelyActive].contains(weightGoalState.activityLevel)
        let body = canopy.setup.body.profile.map {
            SuggestedMacros.Body(age: $0.age, heightInches: $0.heightFeet * 12 + $0.heightInches, pounds: Double($0.weightPounds))
        }
        return SuggestedMacros(calories: calories, body: body, aim: aim, isVeryActive: isVeryActive)
    }

    /// The app fills in standard goals by itself, so for someone new only a different one was chosen.
    private func canopySetupKeepsGoal(_ key: String) -> Bool {
        if canopy.setup.editedGoals.contains(key) { return true }
        guard let saved = nutrientGoals[key], canopy.setup.savedGoals.contains(key) else { return false }
        return canopy.setup.isReplay || !dailyEntryArchive.isEmpty || saved != NutrientCatalog.definition(for: key).defaultGoal
    }

    private func canopySetupGoal(for key: String, suggested: SuggestedMacros) -> Int {
        if canopySetupKeepsGoal(key), let goal = nutrientGoals[key] { return goal }
        return suggested.goal(for: key) ?? NutrientCatalog.definition(for: key).defaultGoal
    }

    private func setCanopySetupGoal(_ key: String, to goal: Int) {
        canopy.setup.editedGoals.insert(key)
        nutrientGoals[key] = goal
    }

    private func canopySetupGoalSheet(_ nutrient: NutrientDefinition) -> some View {
        let suggested = canopySetupMacros
        let goal = Binding(
            get: { canopySetupGoal(for: nutrient.key, suggested: suggested) },
            set: { new in
                // Closing the sheet saves too, which on its own doesn't make a suggestion the person's choice.
                guard new != canopySetupGoal(for: nutrient.key, suggested: suggested) else { return }
                setCanopySetupGoal(nutrient.key, to: new)
            }
        )
        return CanopyAmountSheet(title: "\(nutrient.name) goal") {
            if nutrient.key == ProteinByWeight.nutrientKey {
                CanopyProteinGoal(
                    nutrient: nutrient, goal: goal,
                    rate: Binding(get: { proteinPerPound }, set: { rate in
                        // Following weight starts from the goal on screen, even one that was only suggested.
                        setCanopySetupGoal(nutrient.key, to: goal.wrappedValue)
                        proteinPerPound = rate
                    }),
                    weight: proteinGoalWeight
                )
            } else {
                CanopyGoalAmount(
                    title: nutrient.name, unit: "\(nutrient.unit) a day",
                    value: Binding(get: { Double(goal.wrappedValue) }, set: { goal.wrappedValue = Int($0.rounded()) }),
                    range: Double(nutrient.minGoal)...Double(nutrient.maxGoal), step: Double(nutrient.step)
                )
            }
        }
        .canopyAlwaysDark()
        // For the sheet's glass, which otherwise follows the phone's light look and hides light words.
        .preferredColorScheme(.dark)
    }

    private var alpineReviewGoals: some View {
        let suggested = canopySetupMacros
        let nutrients = availableNutrients.filter { trackedNutrientKeys.contains($0.key) }
        return VStack(spacing: 12) {
            ForEach(nutrients) { nutrient in
                CanopyStackingRow {
                    Text(CanopyNutrientChoices.title(nutrient, among: availableNutrients)).foregroundStyle(Canopy.headSecondary)
                    CanopyRowSpacer(minLength: 12)
                    Text("\(canopySetupGoal(for: nutrient.key, suggested: suggested).formatted()) \(nutrient.unit)")
                        .fontWeight(.semibold).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 18)
    }

    private var alpineReviewWords: some View {
        VStack(spacing: 22) {
            Text("You’re all set.").font(.largeTitle.bold())
            alpineTarget
            if !trackedNutrientKeys.isEmpty {
                alpineReviewGoals
            }
            Button("Edit goal") { canopy.setup.path = [.details, .goal] }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 500)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
    }

    private var alpineReview: some View {
        AlpineScenePage {
            alpineReviewWords.padding(.bottom, 20)
        } phone: {
            AlpineHero().padding(.top, -110).padding(.bottom, -30)
            alpineReviewWords
        }
        .background(Canopy.head.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .alpineBar {
            AlpineAction(title: "Start tracking") {
                let suggested = canopySetupMacros
                for key in trackedNutrientKeys {
                    nutrientGoals[key] = canopySetupGoal(for: key, suggested: suggested)
                }
                completeOnboarding()
            }
            // The button is 360 wide on an iPad.
            .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 404 : .infinity)
        }
    }

    // MARK: - Steps

    /// Picks up what is already known, so replaying setup changes nothing by itself.
    private func startCanopySetup() {
        guard !canopy.setup.hasStarted else { return }
        var setup = CanopySetup()
        setup.hasStarted = true
        setup.isReplay = canopy.setup.isReplay
        setup.savedGoals = Set(nutrientGoals.keys)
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

    /// Opens setup again, on the current plan.
    func replaySetup() {
        canopy.setup = CanopySetup()
        canopy.setup.isReplay = true
        canopy.goalSheet = nil
        canopy.isSettingsPushed = false
        hasCompletedOnboarding = false
    }

    private func connectCanopyHealth() async {
        await requestUnifiedHealthAccessAndRefresh()
        let known = await HealthKitReader.bodyDetails(store: HKHealthStore())
        guard canopy.setup.isConnecting, !hasCompletedOnboarding else { return }
        withAnimation {
            canopy.setup.fromHealth = canopy.setup.body.fill(
                age: known.age, sex: known.sex, heightInches: known.heightInches, weightPounds: known.weightPounds
            )
            canopy.setup.source = .health
            canopy.setup.isConnecting = false
            canopy.setup.path = [.details]
        }
    }

    private func saveCanopyBody() {
        let restingBefore = resolvedBMRCalories
        if canopy.setup.source == .measured {
            storedManualBMRCalories = canopy.setup.restingCalories
            bmrSourceRaw = BMRSource.manual.rawValue
        } else if canopy.setup.source == .health, canopy.setup.fromHealth.count == CanopyBodyDetails.Field.allCases.count,
                  healthKitService.profile != nil {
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
