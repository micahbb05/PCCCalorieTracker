import HealthKit
import SwiftUI

/// Setup in seven steps: body details, goal, activity, nutrients, color, PCC menu, sharing. The header shows the calories they work out to.
struct CanopySetup {
    enum Step: Hashable { case details, goal, activity, nutrients, color, menu, sharing, review, ownCalories }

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
    /// Setup was finished before, and only body details are missing. The same pages, without the other steps.
    var isDetailsOnly = false
    var ownCalories = 2000
    /// Continue was tapped before every detail was usable.
    var showsMissingDetails = false
    /// Nothing has been logged or planned before, so setup picks where to start.
    var isNew = false
    var hasPlan = false
    /// The goal follows activity or stays the same because of what was picked, not where setup started.
    var hasSeenActivity = false
    /// Resting burn and activity on recent days in Apple Health.
    var recentDays: [(resting: Int, activity: Int)] = []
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

extension ContentView {

    var canopyOnboarding: some View {
        NavigationStack(path: $canopy.setup.path) {
            AnyView(alpineWelcome)
                .navigationDestination(for: CanopySetup.Step.self) { step in
                    switch step {
                    case .details: AnyView(canopySetupBody.toolbar { canopyRedoSkip(from: .details) })
                    case .goal: AnyView(canopySetupGoal.toolbar { canopyRedoSkip(from: .goal) })
                    case .activity: AnyView(canopySetupActivity.toolbar { canopyRedoSkip(from: .activity) })
                    case .ownCalories: AnyView(canopyOwnCalories)
                    case .nutrients: AnyView(canopySetupNutrients.toolbar { canopySetupSkip(from: .nutrients) })
                    case .color:
                        AnyView(CanopyColorPage(progress: .init(step: 5)) { continueCanopySetup(from: .color, to: .menu) }
                            .toolbar { canopySetupSkip(from: .color) })
                    case .menu:
                        AnyView(CanopyMenuQuestion(progress: .init(step: 6), isReturning: false) {
                            continueCanopySetup(from: .menu, to: .sharing)
                        }
                        .toolbar { canopySetupSkip(from: .menu) })
                    case .sharing:
                        AnyView(CanopySharingQuestion(progress: .init(step: 7)) { _ in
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

    /// The calorie goal needs the first three steps, so only the ones after them can be skipped.
    private func canopySetupSkip(from step: CanopySetup.Step) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Skip") { continueCanopySetup(from: step, to: .review) }
                .accessibilityHint("Skips the rest of setup")
        }
    }

    /// Someone going through setup again already has a goal, so the first steps can be skipped too.
    @ToolbarContentBuilder
    private func canopyRedoSkip(from step: CanopySetup.Step) -> some ToolbarContent {
        if canopyCanSkipFromStart { canopySetupSkip(from: step) }
    }

    private var canopyCanSkipFromStart: Bool { canopy.setup.isReplay && !isMissingGoalDetails }

    private var canopyWelcome: AlpineWelcome {
        guard canopy.setup.isDetailsOnly else { return AlpineWelcome() }
        return AlpineWelcome(
            title: "A few details\nare missing.",
            detail: "Your food and settings are still here. Your calorie goal needs your age, sex, height, and weight."
        )
    }

    private var alpineWelcome: some View {
        canopyWelcome
        .background(Canopy.head.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                CanopySetupTitle()
            }.sharedBackgroundVisibility(.hidden)
            // Opened again from Settings, there is already a goal to go back to.
            if canopyCanSkipFromStart {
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
                if canopy.setup.isDetailsOnly {
                    Button("Set my own calories") { canopy.setup.path = [.ownCalories] }
                        .frame(minHeight: 44)
                        .foregroundStyle(Canopy.arc)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
            }
            // The button is 360 wide on an iPad.
            .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 404 : .infinity)
            .padding(.bottom, 10)
        }
        .disabled(canopy.setup.isConnecting)
    }

    private var canopySetupBody: some View {
        AlpinePage(progress: canopy.setup.isDetailsOnly ? nil : .init(step: 1), title: "About you", detail: canopy.setup.source == .measured
                          ? "Enter the calories you burn at rest from your own test."
                          : "We use these details to estimate how many calories you burn at rest.", note: nil) {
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
            if canopy.setup.showsMissingDetails, canopySetupRestingCalories == nil, let problem = canopySetupProblem {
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
                    if let problem = canopySetupProblem {
                        AccessibilityNotification.Announcement(problem).post()
                    }
                    return
                }
                canopy.setup.showsMissingDetails = false
                saveCanopyBody()
                guard !canopy.setup.isDetailsOnly else { return finishCanopyDetails() }
                startCanopyPlan()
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
        guard canopy.setup.source == .measured else { return CalorieModelEngine.bmr(for: canopy.setup.body.profile) }
        return canopy.setup.restingCalories > 0 ? canopy.setup.restingCalories : nil
    }

    private var canopySetupProblem: String? {
        canopy.setup.source == .measured ? "Add your measured calories to continue." : canopy.setup.body.problem
    }

    // MARK: - Your goal

    private var canopySetupGoal: some View {
        let isOwn = canopyBasis == .fixed
        let direction = canopyDirection
        return AlpinePage(progress: .init(step: 2), title: isOwn ? "Set your own calories" : "What’s your goal?") {
            if isOwn {
                CanopyGoalAmount(
                    title: "Calories each day", unit: "calories every day",
                    value: Binding(get: { Double(storedFixedGoalCalories) }, set: { storedFixedGoalCalories = Int($0.rounded()) }),
                    range: 800...6000, step: 50, onPreview: { canopy.goalPreview = $0 }
                )
            } else {
                VStack(spacing: 10) {
                    canopySetupDirection(.lose, "Lose weight", "arrow.down.right")
                    canopySetupDirection(.maintain, "Maintain weight", "equal")
                    canopySetupDirection(.gain, "Gain weight", "arrow.up.right")
                }
                if direction == .maintain {
                    Text("Eat about what you burn and hold your weight steady.")
                        .foregroundStyle(Canopy.headSecondary)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("How fast?").font(.headline).accessibilityAddTraits(.isHeader)
                        canopyPaceControl { canopy.goalPreview = $0 }
                    }
                }
            }
            Button(isOwn ? "Help me choose instead" : "Set my own calories") {
                Haptics.impact(.light)
                dismissKeyboard()
                saveCanopyGoalPreview()
                withAnimation(.snappy) { isOwn ? setCanopyBasis(.weighIns) : setOwnCanopyCalories() }
            }
            .foregroundStyle(Canopy.arc)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .alpineBar {
            AlpineAction(title: "Continue") {
                dismissKeyboard()
                saveCanopyGoalPreview()
                normalizeTrackingState()
                guard canopyBasis != .fixed else { return canopy.setup.path = [.details, .goal, .nutrients] }
                if canopy.setup.isNew, !canopy.setup.hasSeenActivity {
                    setCanopyBasis(canopy.stepAccess.hasSteps == true ? .burned : .weighIns)
                }
                canopy.setup.hasSeenActivity = true
                canopy.setup.path = [.details, .goal, .activity]
            }
        }
        // Decides where the next page starts.
        .task(id: scenePhase) { await lookForSteps() }
    }

    private func canopySetupDirection(_ direction: CanopyDirection, _ title: String, _ symbol: String) -> some View {
        CanopyChoiceCard(title: title, symbol: symbol, isSelected: canopyDirection == direction) {
            dismissKeyboard()
            withAnimation(.snappy) { setCanopyDirection(direction) }
        }
    }

    private func setOwnCanopyCalories() {
        // Someone new starts from what the app would have picked.
        if canopy.setup.isNew { storedFixedGoalCalories = min(max((weightGoalPlan.calories + 25) / 50 * 50, 800), 6000) }
        setCanopyBasis(.fixed)
    }

    // MARK: - Following activity

    private var canopySetupActivity: some View {
        let follows = canopyBasis == .burned, showsFollowing = follows || canopy.stepAccess.isAsking
        return AlpinePage(progress: .init(step: 3), title: "Should your goal follow your activity?") {
            VStack(alignment: .leading, spacing: 10) {
                CanopyChoiceCard(
                    title: "Yes, adjust it each day", detail: canopyFollowsActivityDetail, isSelected: showsFollowing
                ) { followCanopyActivity() } picture: { CanopyWeekOfGoals(followsActivity: true) }
                CanopyChoiceCard(
                    title: "No, keep it the same", detail: "One goal, based on your usual activity.", isSelected: !showsFollowing
                ) { stopFollowingCanopyActivity(.weighIns) } picture: { CanopyWeekOfGoals(followsActivity: false) }
                if !follows {
                    CanopyUsualActivityRow(level: canopyUsualActivity, isFromHealth: canopyIsActivityFromHealth)
                }
            }
            CanopyWeighInNote().padding(.horizontal, 4)
        }
        .task(id: canopy.stepAccess.hasSteps) { await readCanopySetupActivity() }
        .task(id: scenePhase) { await lookForSteps() }
        .alpineBar {
            canopySetupResult
            AlpineAction(title: "Continue") {
                canopy.stepAccess.isAsking = false
                continueCanopySetup(from: .activity, to: .nutrients)
            }
        }
    }

    /// What the choice comes to.
    private var canopySetupResult: some View {
        let result = canopySetupGoalText
        return CanopyStackingRow(alignment: .firstTextBaseline) {
            Text(result.title).foregroundStyle(Canopy.headSecondary)
            CanopyRowSpacer(minLength: 12)
            Text("\(result.calories) cal")
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 24)
        .frame(maxWidth: 548)
        .accessibilityElement(children: .combine)
    }

    private var canopySetupGoalText: (title: String, calories: String) {
        guard canopyBasis == .burned else { return ("Your daily goal", weightGoalPlan.calories.formatted()) }
        let pace = canopyPace, resting = resolvedBMRCalories, adjustment = burnAdjustment
        func goal(_ activity: Int) -> Double {
            max(Double(adjustment.burned(formula: resting + activity, resting: resting)) + pace, 1)
        }
        let days = canopy.setup.recentDays.map(\.activity).sorted()
        guard days.count >= 7 else { return ("Before exercise", Int(goal(0).rounded()).formatted()) }
        // Leaves out the few quietest and busiest days.
        let edge = Int((Double(days.count) * 0.15).rounded())
        let ends = [days[edge], days[days.count - 1 - edge]].map { (Int((goal($0) / 10).rounded()) * 10).formatted() }
        return ("Most days", ends[0] == ends[1] ? ends[0] : ends.joined(separator: "–"))
    }

    private func readCanopySetupActivity() async {
        guard canopy.stepAccess.hasSteps == true, canopy.setup.recentDays.isEmpty,
              let first = trailingDayIdentifiers(endingAt: Date(), count: 28, endingOffsetDays: 1).first else { return }
        #if DEBUG
        let test = Self.activityForTests?.map { (resting: resolvedBMRCalories, activity: $0) }
        #else
        let test: [(resting: Int, activity: Int)]? = nil
        #endif
        let days: [(resting: Int, activity: Int)]
        if let test { days = test } else { days = await measuredHistory(from: first).map { Array($0.values) } ?? [] }
        guard !days.isEmpty, !hasCompletedOnboarding else { return }
        withAnimation(.snappy) { canopy.setup.recentDays = days }
        guard weightGoalState.hasPickedActivity != true, weightGoalState.estimateConfidence == .starting,
              let level = TDEEActivityLevel.matching(canopy.setup.recentDays) else { return }
        weightGoalState.activityLevel = level
        weightGoalState.hasPickedActivity = false
        weightGoalState.estimatedTDEECalories = nil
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

    private var canopySetupReferenceWeight: Double {
        max(weightGoalState.trendWeightPounds ?? effectiveHealthProfile.map { Double($0.weightPounds) } ?? 170, 1)
    }

    func setCanopySetupChange(_ pounds: Double) {
        weightGoalState.weeklyChangePounds = pounds
        weightGoalState.weeklyRateFraction = pounds / canopySetupReferenceWeight
    }

    // MARK: - Nutrients

    private var canopySetupNutrients: some View {
        let suggested = canopySetupMacros
        return AlpinePage(progress: .init(step: 4), title: "What matters to you?", detail: "Choose what to track alongside calories. You can change this anytime.") {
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
        setup.isReplay = canopy.setup.isReplay || Self.isRedoingSetup
        if canopy.setup.isDetailsOnly {
            setup.isDetailsOnly = true
            // Typed into setup before iCloud said it was already finished.
            setup.body = canopy.setup.body
            setup.ownCalories = storedFixedGoalCalories
        }
        setup.savedGoals = Set(nutrientGoals.keys)
        // The number the app starts with is only a stand-in, so it isn't offered as someone's own.
        let hasMeasured = bmrSource == .manual || storedManualBMRCalories != 1800
        setup.restingCalories = hasMeasured ? min(max(storedManualBMRCalories, 800), 4000) : 0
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

    /// Where someone new starts. Not until the goal page, because saved data may still be loading when setup opens.
    private func startCanopyPlan() {
        guard !canopy.setup.hasPlan else { return }
        canopy.setup.hasPlan = true
        canopy.setup.isNew = !canopy.setup.isReplay && dailyEntryArchive.values.allSatisfy(\.isEmpty)
        guard canopy.setup.isNew else { return }
        caloriePlanningModeRaw = CaloriePlanningMode.weightGoal.rawValue
        storedPaceUnitRaw = WeightPace.Unit.pounds.rawValue
        setCanopySetupChange(-1)
        weightGoalState.activityLevel = .lightlyActive
        weightGoalState.estimatedTDEECalories = nil
    }

    /// Opens setup again, on the current plan.
    func replaySetup() {
        canopy.setup = CanopySetup()
        canopy.setup.isReplay = true
        Self.isRedoingSetup = true
        canopy.goalSheet = nil
        canopy.isSettingsPushed = false
        hasCompletedOnboarding = false
    }

    private func connectCanopyHealth() async {
        await requestUnifiedHealthAccessAndRefresh()
        await lookForSteps()
        let known = await HealthKitReader.bodyDetails(store: HKHealthStore())
        guard canopy.setup.isConnecting, !hasCompletedOnboarding || canopy.setup.isDetailsOnly else { return }
        withAnimation {
            canopy.setup.fromHealth = canopy.setup.body.fill(
                age: known.age, sex: known.sex, heightInches: known.heightInches, weightPounds: known.weightPounds
            )
            canopy.setup.source = .health
            canopy.setup.isConnecting = false
            if canopy.setup.isDetailsOnly, canopy.setup.fromHealth.count == CanopyBodyDetails.Field.allCases.count {
                saveCanopyBody()
                finishCanopyDetails()
            } else {
                canopy.setup.path = [.details]
            }
        }
    }

    /// Kept, so Skip is still there after the app is closed partway through.
    static var isRedoingSetup: Bool {
        get { UserDefaults.standard.bool(forKey: "isRedoingSetup") }
        set { UserDefaults.standard.set(newValue ? true : nil, forKey: "isRedoingSetup") }
    }

    // MARK: - Missing details

    /// The goal comes from body details, and there are none, so it would be a guess.
    var isMissingGoalDetails: Bool {
        AppUI.isCanopy && canopyBasis != .fixed && bmrSource != .manual
            && !shouldUseSyncedPrimaryHealthSource && CalorieModelEngine.bmr(for: resolvedBMRProfile) == nil
    }

    /// Asks for body details that didn't come back, such as after reinstalling, since they aren't kept in iCloud.
    /// Only once iCloud and Health have been read, and never over something that's open.
    /// Runs the check when all of this comes true, in whatever order, and again each time the app is opened.
    var canCheckForMissingDetails: Bool {
        scenePhase == .active && hasCompletedOnboarding && hasBootstrappedCloudSync && isMissingGoalDetails
    }

    func askForMissingDetails() async {
        #if DEBUG
        // Screen tests that start past setup have no details, and most are about something else.
        if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["hasCompletedOnboarding"] != nil,
           ProcessInfo.processInfo.environment["ASKS_FOR_DETAILS"] == nil { return }
        #endif
        guard canCheckForMissingDetails else { return }
        // Health can be out of reach for a moment, such as right after unlocking.
        var hasNoProfile = await HealthKitReader.hasNoProfile(store: HKHealthStore())
        for _ in 0..<5 where hasNoProfile == nil {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            hasNoProfile = await HealthKitReader.hasNoProfile(store: HKHealthStore())
        }
        // Reading takes a moment, so all of it is checked again.
        guard hasNoProfile == true, !Task.isCancelled, hasCompletedOnboarding, isMissingGoalDetails, !canopy.isAskingForDetails,
              canopy.isShowingWhatsNew || !isShowingModal, canopy.goalSheet == nil, !canopy.isSettingsPushed else { return }
        var setup = CanopySetup()
        setup.isDetailsOnly = true
        setup.body = canopy.setup.body
        canopy.setup = setup
        withAnimation { canopy.isAskingForDetails = true }
    }

    private func finishCanopyDetails() {
        dismissKeyboard()
        seedWeightGoalFromCurrentProfileIfNeeded()
        saveWeightGoalState()
        scheduleAdaptiveWeightGoalEvaluation(force: true)
        syncCurrentDayGoalArchive()
        persistStateSnapshot()
        withAnimation { canopy.isAskingForDetails = false }
        canopy.setup = CanopySetup()
    }

    private var canopyOwnCalories: some View {
        AlpinePage(progress: nil, title: "Set your own calories", detail: "Your goal stays at this number until you change it.", note: nil) {
            CanopyGoalAmount(
                title: "Calories each day", unit: "calories every day",
                value: Binding(get: { Double(canopy.setup.ownCalories) }, set: { canopy.setup.ownCalories = Int($0.rounded()) }),
                range: 800...6000, step: 50, onPreview: { canopy.goalPreview = $0 }
            )
        }
        .alpineBar {
            AlpineAction(title: "Continue") {
                dismissKeyboard()
                let calories = canopy.goalPreview.map { Int($0.rounded()) } ?? canopy.setup.ownCalories
                canopy.goalPreview = nil
                setCanopyBasis(.fixed)
                storedFixedGoalCalories = calories
                finishCanopyDetails()
            }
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
