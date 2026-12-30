import HealthKit
import SwiftUI

extension ContentView {

    // MARK: - Goals

    var canopyGoals: some View {
        Group {
            if isCurrentDevicePrimaryHealthSource {
                canopyEditableGoals
            } else {
                canopyReadOnlyGoals
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                CanopySettingsButton { canopy.isSettingsPushed = true } openSheet: { canopy.goalSheet = .settings }
            }
        }
        .navigationDestination(isPresented: $canopy.isSettingsPushed) { AnyView(canopySettings) }
        .canopySheet(item: $canopy.goalSheet) { AnyView(canopyGoalSheet($0)) }
    }

    /// What the primary device's goals are set to, laid out to be read instead of changed.
    var canopyReadOnlyGoals: some View {
        CanopyScreen(title: "Goals") {
            let goal = displayedCalorieGoal
            VStack(spacing: 16) {
                VStack(spacing: 2) {
                    Text(goal?.formatted() ?? "—")
                        .canopyBigNumber(60)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text(goal == nil ? "Waiting for your primary device" : "calories today")
                        .foregroundStyle(Canopy.headSecondary)
                }
                .accessibilityElement(children: .combine)
                if let goal, canopyBasis != .fixed { canopyGoalBreakdown(goal) }
            }
        } rows: {
            AnyView(canopySharedPlan)
                .canopyFirstRow()
                .listRowSeparator(.hidden)
            CanopySectionTitle(title: "Fine-tuning")
            CanopySharedSettings(settings: canopySharedSettings)
                .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 10, trailing: 20))
                .listRowSeparator(.hidden)
            if !trackedNutrientKeys.isEmpty {
                CanopySectionTitle(
                    title: "Nutrients", detail: proteinPerPound > 0 && trackedNutrientKeys.contains(ProteinByWeight.nutrientKey)
                        ? "Protein at \(ProteinByWeight.text(proteinPerPound))" : nil
                )
                canopyNutrientGoalList(onOpen: nil)
            }
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").accessibilityHidden(true)
                Text("Change goals on your primary device")
            }
            .font(.footnote)
            .foregroundStyle(Canopy.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private var canopySharedPlan: some View {
        let basis = canopyBasis
        if let breakPlan {
            canopyBreakNote(breakPlan)
                .padding(10)
                .background(Canopy.fill, in: .rect(cornerRadius: 20))
        } else if basis == .fixed {
            CanopySharedPlan(
                symbol: "target", title: "Fixed", detail: "\(fixedGoalCalories.formatted()) calories every day", basis: basis.title, days: nil
            )
        } else {
            let direction = canopyDirection
            CanopySharedPlan(
                symbol: direction == .lose ? "arrow.down.right" : direction == .gain ? "arrow.up.right" : "equal",
                title: direction.rawValue,
                detail: canopySharedAmount(direction),
                basis: basis.title,
                days: basis == .burned && useWeekendDeficit ? .init(
                    title: GoalDays.title(differentGoalDays, calendar: centralCalendar),
                    detail: "\(weekendDeficitCalories.formatted()) calorie \(goalType == .surplus ? "surplus" : "deficit")",
                    days: differentGoalDays
                ) : nil
            )
        }
    }

    private func canopySharedAmount(_ direction: CanopyDirection) -> String {
        if direction == .maintain { return "Eat about what you burn" }
        if canopyBasis == .burned {
            return direction == .gain ? "\(surplusCalories.formatted()) calorie surplus" : "\(deficitCalories.formatted()) calorie deficit"
        }
        guard let pounds = canopyKnownWeeklyPounds else { return "A steady pace each week" }
        return "\(abs(pounds).formatted(.number.precision(.fractionLength(0...2)))) lb a week"
    }

    private var canopySharedSettings: [CanopySharedSettings.Setting] {
        let basis = canopyBasis
        var settings: [CanopySharedSettings.Setting] = []
        if basis != .fixed {
            let isBalancing = calorieBalanceState.isEnabled
            settings.append(.init(
                title: "Balance out over days", value: canopyBalanceSummary,
                detail: isBalancing && goalTypeForDay(todayDayIdentifier) == .deficit
                    ? (calorieBalanceState.countsOverGoal ? "Counts over your goal" : "Counts over what you burn") : nil,
                symbol: "arrow.left.arrow.right", isOn: isBalancing && breakPlan == nil
            ))
            settings.append(.init(title: "Save up", value: canopySaveUpSummary, symbol: "calendar.badge.plus", isOn: saveUpPlan != nil))
            if breakPlan != nil || canopyDirection != .maintain {
                settings.append(.init(
                    title: "Take a break", value: breakPlan?.summary(on: todayDayIdentifier) ?? "Off",
                    symbol: "pause.circle", isOn: breakPlan != nil
                ))
            }
        }
        if basis != .fixed {
            let isOn = calibrationState.isEnabled
            settings.append(.init(
                title: "Smart adjustment", value: isOn ? "On" : "Off",
                detail: nil,
                symbol: "slider.horizontal.3", isOn: isOn
            ))
        }
        settings.append(.init(
            title: "Burned at rest",
            value: bmrSource == .manual ? "\(manualBMRCalories.formatted()) cal" : bmrSource == .bodyDetails ? "Body details" : "Apple Health",
            detail: bmrSource == .manual ? "Entered by hand" : nil,
            symbol: "moon", isOn: nil
        ))
        return settings
    }

    private var canopyEditableGoals: some View {
        CanopyScreen(
            title: "Goals",
            collapsedSubtitle: canopyPreviewGoal.map { "\($0.formatted()) calories today" }
        ) {
            canopyGoalsHeader
        } rows: {
            AnyView(canopyPlan)
            // Before the nutrients, which rarely change.
            AnyView(canopyFineTuning)
            AnyView(canopyNutrientGoals)
        }
        .modifier(CanopyGoalTypingBar(
            title: canopySetGoalTitle,
            isEnabled: canopy.goalSheet == nil
        ))
    }

    /// Names the number being typed, not the day's total, which also moves with calories burned and balancing.
    private var canopySetGoalTitle: String {
        let typed = canopy.goalPreview
        if canopyBasis == .fixed {
            return "Set goal to \((typed.map { Int($0) } ?? storedFixedGoalCalories).formatted()) cal"
        }
        let calories = typed ?? abs(canopyPace)
        switch canopyPaceUnit.wrappedValue {
        case .pounds:
            let pounds = WeightPace.pounds(forCalories: calories)
            return "Set \(pounds.formatted(.number.precision(.fractionLength(0...2)))) lb a week"
        case .calories:
            return "Set \(Int(calories.rounded()).formatted()) cal \(canopyDirection == .gain ? "surplus" : "deficit")"
        }
    }

    // MARK: - Header

    /// Today's goal, including a pace that is still being dragged.
    private var canopyPreviewGoal: Int? {
        guard let shown = displayedCalorieGoal else { return nil }
        guard let pace = canopy.goalPreview else { return shown }
        var settings = calorieGoalSettings
        switch canopyBasis {
        case .weighIns:
            var state = weightGoalState
            state.weeklyChangePounds = WeightPace.pounds(forCalories: canopyDirection == .gain ? pace : -pace)
            settings.weightGoalCalories = CalorieModelEngine.weightGoalPlan(
                state: state,
                bmr: resolvedBMRCalories,
                profileWeightPounds: effectiveHealthProfile?.weightPounds
            ).calories
        case .burned:
            let calories = Int(pace.rounded())
            if goalType == .surplus { settings.surplusCalories = calories } else { settings.deficitCalories = calories }
        case .fixed:
            settings.fixedGoalCalories = Int(pace)
        }
        return settings.goal(burned: burnedCaloriesToday, on: todayDayIdentifier, balance: calorieBalanceState)
    }

    private var canopyGoalsHeader: some View {
        let goal = canopyPreviewGoal
        return VStack(spacing: 16) {
            VStack(spacing: 2) {
                Text(goal?.formatted() ?? "--")
                    .canopyBigNumber(60)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: Double(goal ?? 0)))
                Text("calories today")
                    .foregroundStyle(Canopy.headSecondary)
            }
            .accessibilityElement(children: .combine)
            if canopyBasis == .fixed {
                Text("The same every day")
                    .font(.footnote)
                    .foregroundStyle(Canopy.headSecondary)
            } else if let goal {
                canopyGoalBreakdown(goal)
            }
        }
        .animation(.snappy, value: goal)
    }

    /// Burned, plus or minus the plan and any balancing, adding up to the number above.
    private func canopyGoalBreakdown(_ goal: Int) -> some View {
        let burned = burnedCaloriesToday
        let balancing = -calorieBalanceDailyAdjustmentCalories
        let saving = saveUpPlan?.change(on: todayDayIdentifier) ?? 0
        let planned = goal - burned - balancing - saving
        return CanopyStackingRow(alignment: .top, spacing: balancing != 0 && saving != 0 ? 16 : 24, stackedAlignment: .center, stackedSpacing: 10) {
            canopyHeaderFigure("You burn", burned.formatted())
            if planned != 0 { canopyHeaderFigure(planned < 0 ? "To lose" : "To gain", canopySigned(planned)) }
            if balancing != 0 { canopyHeaderFigure("Balancing", canopySigned(balancing)) }
            if saving != 0 { canopyHeaderFigure(saving > 0 ? "Saved up" : saveUpPlan?.hasBegun(on: todayDayIdentifier) == true ? "Paying back" : "Saving up", canopySigned(saving)) }
        }
    }

    private func canopyHeaderFigure(_ title: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(.white)
            Text(title)
                .font(.footnote)
                .foregroundStyle(Canopy.headSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }

    private func canopySigned(_ value: Int) -> String {
        "\(value < 0 ? "−" : "+") \(abs(value).formatted())"
    }

    // MARK: - What the goal is based on

    enum CanopyBasis: CaseIterable {
        case burned, weighIns, fixed

        var title: String {
            switch self {
            case .burned: "Follows activity"
            case .weighIns: "Same every day"
            case .fixed: "My own number"
            }
        }
    }

    enum CanopyDirection: String, CaseIterable {
        case lose = "Lose", maintain = "Maintain", gain = "Gain"
    }

    var canopyBasis: CanopyBasis {
        if caloriePlanningMode == .weightGoal { return .weighIns }
        return goalType == .fixed ? .fixed : .burned
    }

    /// The pace carries over, whichever way it was set.
    func setCanopyBasis(_ basis: CanopyBasis) {
        let old = canopyBasis
        guard basis != old else { return }
        let pace = old == .fixed ? canopyPaceBeforeFixed : canopyPace
        if basis == .fixed {
            // Kept in both places, for when the goal stops being fixed.
            setCanopyWeeklyPounds(WeightPace.pounds(forCalories: pace))
            caloriePlanningModeRaw = CaloriePlanningMode.calorieBased.rawValue
            goalTypeRaw = GoalType.fixed.rawValue
            return
        }
        caloriePlanningModeRaw = (basis == .weighIns ? CaloriePlanningMode.weightGoal : .calorieBased).rawValue
        setCanopyPace(pace, for: basis)
    }

    private var canopyPaceBeforeFixed: Double {
        // Zero is maintaining. Only someone who never had a pace gets one.
        guard weightGoalState.weeklyChangePounds != nil else { return -Double(storedDeficitCalories) }
        return WeightPace.calories(forPounds: canopyWeeklyChange.wrappedValue)
    }

    // MARK: - Pace

    /// Calories a day above what is burned, or below when negative.
    var canopyPace: Double {
        if caloriePlanningMode == .weightGoal { return WeightPace.calories(forPounds: canopyWeeklyChange.wrappedValue) }
        return Double(goalType == .surplus ? storedSurplusCalories : -storedDeficitCalories)
    }

    private func setCanopyPace(_ calories: Double, for basis: CanopyBasis) {
        if basis == .weighIns {
            setCanopyWeeklyPounds(WeightPace.pounds(forCalories: calories))
        } else if calories < 0 {
            storedDeficitCalories = Int(-calories.rounded())
            goalTypeRaw = GoalType.deficit.rawValue
        } else {
            // Maintaining is a surplus of zero, so days over and under what you burn can both be balanced.
            storedSurplusCalories = Int(calories.rounded())
            if calories == 0 { useWeekendDeficit = false }
            goalTypeRaw = GoalType.surplus.rawValue
        }
    }

    private func setCanopyWeeklyPounds(_ pounds: Double) {
        // Setup saves it at the end, with everything else.
        if hasCompletedOnboarding { canopyWeeklyChange.wrappedValue = pounds } else { setCanopySetupChange(pounds) }
    }

    /// People who set calories before keep doing so.
    var canopyPaceUnit: Binding<WeightPace.Unit> {
        Binding(
            get: { WeightPace.Unit(rawValue: storedPaceUnitRaw) ?? (caloriePlanningMode == .weightGoal ? .pounds : .calories) },
            set: { storedPaceUnitRaw = $0.rawValue }
        )
    }

    /// The control for how fast, wherever it's shown. Ignores a late save once the goal is another kind.
    func canopyPaceControl(onPreview: @escaping (Double?) -> Void = { _ in }) -> some View {
        let basis = canopyBasis, direction = canopyDirection
        return CanopyPaceControl(
            isLosing: direction == .lose,
            calories: Binding(
                get: { abs(canopyPace) },
                set: { calories in
                    guard canopyBasis == basis, canopyDirection == direction else { return }
                    setCanopyPace(direction == .lose ? -calories : calories, for: basis)
                }
            ),
            most: basis == .burned
                ? 2500 : WeightPace.calories(forPounds: AdaptiveWeightGoalEngine.maximumWeeklyChangePounds),
            unit: canopyPaceUnit,
            onPreview: onPreview
        )
        .id("\(basis) \(direction)")
    }

    /// Weekends are set as calories below burned, so only a goal to lose counted that way can have them.
    var canopyCanSetWeekendGoal: Bool { canopyBasis == .burned && canopyDirection == .lose && !useWeekendDeficit }

    var canopyDirection: CanopyDirection {
        if caloriePlanningMode == .weightGoal {
            let change = canopyPlannedWeeklyChange
            return abs(change) < 0.001 ? .maintain : (change < 0 ? .lose : .gain)
        }
        let amount = goalType == .surplus ? storedSurplusCalories : storedDeficitCalories
        return amount == 0 ? .maintain : (goalType == .surplus ? .gain : .lose)
    }

    /// A number still being typed, before its control goes away.
    func saveCanopyGoalPreview() {
        guard let typed = canopy.goalPreview else { return }
        canopy.goalPreview = nil
        if canopyBasis == .fixed {
            storedFixedGoalCalories = Int(typed.rounded())
        } else {
            setCanopyPace(canopyDirection == .gain ? typed : -typed, for: canopyBasis)
        }
    }

    func setCanopyDirection(_ direction: CanopyDirection) {
        guard direction != canopyDirection else { return }
        saveCanopyGoalPreview()
        let isPounds = canopyPaceUnit.wrappedValue == .pounds
        let pace: Double = switch direction {
        case .maintain: 0
        case .lose where caloriePlanningMode == .calorieBased && storedDeficitCalories > 0: -Double(storedDeficitCalories)
        case .gain where caloriePlanningMode == .calorieBased && storedSurplusCalories > 0: Double(storedSurplusCalories)
        case .lose: isPounds ? -WeightPace.calories(forPounds: 1) : -500
        case .gain: isPounds ? WeightPace.calories(forPounds: 0.5) : 250
        }
        setCanopyPace(pace, for: canopyBasis)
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

    /// Pounds a week. A secondary uses what the primary sent, since its own plan can be out of date.
    private var canopyPlannedWeeklyChange: Double {
        guard !isCurrentDevicePrimaryHealthSource, let plan = canopySyncedWeightPlan else { return canopyWeeklyChange.wrappedValue }
        return plan.weeklyChangePounds ?? plan.weeklyRateFraction * 170
    }

    /// Nil on a secondary when the pace is a share of the weight, which isn't synced.
    private var canopyKnownWeeklyPounds: Double? {
        isCurrentDevicePrimaryHealthSource ? canopyWeeklyChange.wrappedValue : canopySyncedWeightPlan?.weeklyChangePounds
    }

    private var canopySyncedWeightPlan: SyncedWeightPlanPreferences? {
        decodedArchive(storedSyncedWeightPlanPreferences, as: SyncedWeightPlanPreferences.self)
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
        let basis = canopyBasis
        let direction = canopyDirection
        if basis != .fixed {
            Picker("Goal", selection: Binding(get: { canopyDirection }, set: { dismissKeyboard(); setCanopyDirection($0) })) {
                ForEach(CanopyDirection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .canopySegmented()
            .controlSize(.large)
            .sensoryFeedback(.selection, trigger: direction)
            .disabled(breakPlan != nil)
            .canopyFirstRow()
            .listRowSeparator(.hidden)
        }
        Group {
            if let breakPlan {
                canopyBreakNote(breakPlan)
            } else if basis == .fixed {
                CanopyGoalAmount(
                    title: "Calories each day", unit: "calories every day",
                    value: canopyCalories($storedFixedGoalCalories) { canopyBasis == .fixed },
                    range: 1...6000, step: 50, onPreview: { canopy.goalPreview = $0 }
                )
            } else if direction == .maintain {
                Text("Eat about what you burn and hold your weight steady.")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            } else {
                canopyPaceControl { canopy.goalPreview = $0 }
            }
        }
        .id("\(basis) \(direction) \(breakPlan != nil)")
        .listRowSeparator(.hidden)
        canopyGoalRow("Daily goal", basis.title, opens: .basis)
    }

    /// Ignores a late save from a control that is no longer on screen.
    private func canopyCalories(_ value: Binding<Int>, while isCurrent: @escaping () -> Bool = { true }) -> Binding<Double> {
        Binding(get: { Double(value.wrappedValue) }, set: { if isCurrent() { value.wrappedValue = Int($0.rounded()) } })
    }

    /// A setting that can be on or off says which with its colour too.
    private func canopyGoalRow(
        _ title: String, _ value: String, subtitle: String? = nil, isOn: Bool? = nil, opens sheet: CanopyState.GoalSheet
    ) -> some View {
        Button {
            dismissKeyboard()
            canopy.goalSheet = sheet
        } label: {
            CanopyRow(
                title: title, subtitle: subtitle, showsChevron: true,
                liveValue: Text(value)
                    .fontWeight(isOn == true ? .semibold : .regular)
                    .foregroundStyle(isOn == nil ? Canopy.ink : isOn == true ? Canopy.accent : Canopy.secondary)
            ) { EmptyView() }
                .frame(minHeight: 30)
        }
        .canopyTap(.plain)
    }

    func canopyNote(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Canopy.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .listRowSeparator(.hidden)
    }

    // MARK: - Sheets

    @ViewBuilder
    func canopyGoalSheet(_ sheet: CanopyState.GoalSheet) -> some View {
        switch sheet {
        case .basis:
            canopyGoalSheet("Daily goal", detents: [.large]) { canopyBasisChoices }
        case .settings:
            CanopySheet(closesWithDone: true) { canopySettings }
        case .nutrientList:
            CanopySheet(closesWithDone: true) { canopyNutrientPicker }
                .presentationDragIndicator(.visible)
        case .nutrient(ProteinByWeight.nutrientKey):
            let protein = NutrientCatalog.definition(for: ProteinByWeight.nutrientKey)
            let weight = proteinGoalWeight
            CanopyAmountSheet(title: "\(protein.name) goal") {
                CanopyProteinGoal(
                    nutrient: protein,
                    goal: Binding(
                        get: { nutrientGoals[protein.key] ?? protein.defaultGoal },
                        set: { nutrientGoals[protein.key] = $0 }
                    ),
                    rate: $proteinPerPound,
                    weight: weight
                )
            }
        case let .nutrient(key):
            let nutrient = NutrientCatalog.definition(for: key)
            CanopyAmountSheet(title: "\(nutrient.name) goal") {
                CanopyGoalAmount(
                    title: nutrient.name, unit: "\(nutrient.unit) a day",
                    value: Binding(
                        get: { Double(nutrientGoals[key] ?? nutrient.defaultGoal) },
                        set: { nutrientGoals[key] = Int($0.rounded()) }
                    ),
                    range: Double(nutrient.minGoal)...Double(nutrient.maxGoal), step: Double(nutrient.step)
                )
                .listRowSeparator(.hidden)
            }
        case .suggestedGoals:
            let suggested = canopySuggestedGoals
            CanopySheet {
                CanopySuggestedGoalsPage(
                    suggested: suggested,
                    proteinRate: suggestedProteinRate(suggested)
                ) { useCanopySuggestedGoals(suggested) }
            }
            .canopyDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        case .weekends:
            CanopyAmountSheet(title: "Some days") { canopyWeekends }
        case .balance:
            CanopySheet(closesWithDone: true) { canopyBalancing }
        case .saveUp:
            CanopySheet(closesWithDone: true) {
                CanopySaveUpPage(
                    plan: saveUpPlan,
                    plainGoal: displayedCalorieGoal.map { $0 - (saveUpPlan?.change(on: todayDayIdentifier) ?? 0) },
                    today: todayDayIdentifier,
                    onSave: setSaveUpPlan
                )
            }
        case .takeBreak:
            canopyBreakSheet
        case .adjustment:
            CanopySheet(closesWithDone: true) { canopySmartAdjustment }
        case .burned:
            CanopySheet(closesWithDone: true) { canopyBurned }
        }
    }

    private func canopyGoalSheet(
        _ title: String,
        detents: Set<PresentationDetent>,
        @ViewBuilder rows: () -> some View
    ) -> some View {
        let rows = rows()
        return CanopySheet(closesWithDone: true) {
            List {
                rows
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Canopy.glassLine)
                    .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .canopyDetents(detents)
        .presentationDragIndicator(.visible)
    }

    private var canopyBasisChoices: some View {
        let basis = canopyBasis, selected = canopy.stepAccess.isAsking ? .burned : basis
        return VStack(alignment: .leading, spacing: 12) {
            CanopyChoiceCard(
                title: CanopyBasis.burned.title, detail: canopyFollowsActivityDetail, isSelected: selected == .burned
            ) { followCanopyActivity() } picture: { CanopyWeekOfGoals(followsActivity: true) }
            CanopyChoiceCard(
                title: CanopyBasis.weighIns.title, detail: "One goal, based on your usual activity.", isSelected: selected == .weighIns
            ) { stopFollowingCanopyActivity(.weighIns) } picture: { CanopyWeekOfGoals(followsActivity: false) }
            CanopyChoiceCard(
                title: CanopyBasis.fixed.title, detail: "You pick the calories. Nothing changes them.", isSelected: selected == .fixed
            ) { stopFollowingCanopyActivity(.fixed) }
            if basis == .weighIns {
                CanopyUsualActivityRow(level: canopyUsualActivity, isFromHealth: canopyIsActivityFromHealth)
            }
            if basis != .fixed {
                CanopyWeighInNote().padding(.horizontal, 4).padding(.top, 6)
            }
        }
        .animation(.snappy, value: selected)
        .listRowSeparator(.hidden)
        .task(id: scenePhase) { await lookForSteps() }
    }

    var canopyFollowsActivityDetail: String {
        let access = canopy.stepAccess
        if canopyBasis == .burned {
            // Chosen before steps were needed, so only logged exercise moves the goal.
            if access.hasSteps == false { return "Eat more on days you log exercise." }
        } else if access.isMissing, !access.isAsking {
            return CanopyStepAccess.howToTurnOn
        }
        return "Eat more on active days, less on quiet ones."
    }

    // MARK: - Steps from Apple Health

    /// Asks for Apple Health when there are no steps yet, and keeps the goal as it was if none come through.
    func followCanopyActivity() {
        guard canopyBasis != .burned, !canopy.stepAccess.isAsking else { return }
        // On a secondary, activity comes from the primary device.
        if shouldUseSyncedPrimaryHealthSource || canopy.stepAccess.hasSteps == true {
            withAnimation(.snappy) { setCanopyBasis(.burned) }
            return
        }
        Task {
            guard await askForSteps() else { return }
            withAnimation(.snappy) { setCanopyBasis(.burned) }
        }
    }

    /// Picking another kind of goal also stops waiting for Apple Health.
    func stopFollowingCanopyActivity(_ basis: CanopyBasis) {
        withAnimation(.snappy) {
            canopy.stepAccess.isAsking = false
            setCanopyBasis(basis)
        }
    }

    /// Whether steps came through, unless something else was picked meanwhile.
    @discardableResult
    func askForSteps() async -> Bool {
        guard !canopy.stepAccess.isAsking else { return false }
        withAnimation(.snappy) { canopy.stepAccess.isAsking = true }
        // Apple's sheet only shows once. Without it, the answer would come too fast to see.
        async let pause: Void? = try? Task.sleep(for: .milliseconds(600))
        #if DEBUG
        if Self.stepAnswerForTests != nil { Self.hasAskedForStepsInTest = true } else { await requestUnifiedHealthAccessAndRefresh() }
        #else
        await requestUnifiedHealthAccessAndRefresh()
        #endif
        let found = await readHasSteps()
        _ = await pause
        let isStillAsking = canopy.stepAccess.isAsking
        withAnimation(.snappy) {
            canopy.stepAccess.isAsking = false
            canopy.stepAccess.hasSteps = found ?? canopy.stepAccess.hasSteps
            canopy.stepAccess.isMissing = found != true
        }
        guard isStillAsking else { return false }
        if found != true { AccessibilityNotification.Announcement(CanopyStepAccess.howToTurnOn).post() }
        return found == true
    }

    /// Checks without asking, such as after coming back from the Health app.
    func lookForSteps() async {
        guard scenePhase == .active, !shouldUseSyncedPrimaryHealthSource, !canopy.stepAccess.isAsking,
              let found = await readHasSteps(), canopy.stepAccess.hasSteps != found else { return }
        withAnimation(.snappy) {
            canopy.stepAccess.hasSteps = found
            if found { canopy.stepAccess.isMissing = false }
        }
    }

    /// Any steps in the last four weeks. Nil when Health can't be read right now.
    private func readHasSteps() async -> Bool? {
        #if DEBUG
        if let answer = Self.stepAnswerForTests { return Self.hasAskedForStepsInTest && answer == "allow" }
        if Self.activityForTests != nil { return true }
        #endif
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let now = Date()
        guard let start = CalorieModelEngine.calendar.date(byAdding: .day, value: -28, to: now) else { return nil }
        do {
            return try await !HealthKitReader.dailyTotals(
                for: .stepCount, unit: .count(), in: DateInterval(start: start, end: now), store: HKHealthStore()
            ).isEmpty
        } catch let error as HKError where [.errorAuthorizationNotDetermined, .errorAuthorizationDenied].contains(error.code) {
            return false
        } catch {
            return nil
        }
    }

    var canopyUsualActivity: Binding<TDEEActivityLevel> {
        Binding(get: { weightGoalState.activityLevel }, set: { setUsualActivity($0) })
    }

    /// Filled in from Health, and not changed since.
    var canopyIsActivityFromHealth: Bool {
        canopy.stepAccess.hasSteps != false && weightGoalState.hasPickedActivity == false
    }

    #if DEBUG
    /// Each day's activity calories, for screen tests. The simulator's Health never connects.
    static let activityForTests: [Int]? = ProcessInfo.processInfo.environment["HEALTH_ACTIVITY"].map {
        $0.split(separator: ",").compactMap { Int($0) }
    }

    /// "allow" or "decline", since Apple's sheet never answers there. Until asked, there are no steps.
    private static let stepAnswerForTests = ProcessInfo.processInfo.environment["HEALTH_ANSWER"]
    private static var hasAskedForStepsInTest = false
    #endif

    @ViewBuilder
    private var canopyWeekends: some View {
        Toggle(isOn: $useWeekendDeficit) {
            Text("Different goal on some days")
        }
        if useWeekendDeficit {
            CanopyWeekdayPicker(days: $differentGoalDays) { withAnimation(.snappy) { useWeekendDeficit = false } }
                .listRowSeparator(.hidden)
            CanopyGoalAmount(
                title: goalType == .surplus ? "Surplus on these days" : "Deficit on these days",
                unit: goalType == .surplus ? "calorie surplus" : "calorie deficit",
                value: canopyCalories($storedWeekendDeficitCalories),
                range: 0...2500, step: 50
            )
            .listRowSeparator(.hidden)
        }
    }

    // MARK: - Fine-tuning

    @ViewBuilder
    private var canopyFineTuning: some View {
        let basis = canopyBasis
        CanopySectionTitle(title: "Fine-tuning")
        if basis == .burned {
            canopyGoalRow(
                useWeekendDeficit ? GoalDays.title(differentGoalDays, calendar: centralCalendar) : "Some days",
                useWeekendDeficit
                    ? "\(storedWeekendDeficitCalories.formatted()) \(goalType == .surplus ? "surplus" : "deficit")"
                    : "Off",
                isOn: useWeekendDeficit,
                opens: .weekends
            )
        }
        if basis != .fixed {
            canopyGoalRow("Balance out over days", canopyBalanceSummary, isOn: calorieBalanceState.isEnabled && breakPlan == nil, opens: .balance)
                .disabled(breakPlan != nil)
            canopyGoalRow("Save up", canopySaveUpSummary, isOn: saveUpPlan != nil, opens: .saveUp)
            // Maintaining is already eating what you burn.
            if breakPlan != nil || canopyDirection != .maintain {
                canopyGoalRow(
                    "Take a break", breakPlan?.summary(on: todayDayIdentifier) ?? "Off",
                    isOn: breakPlan != nil, opens: .takeBreak
                )
            }
        }
        if basis != .fixed {
            canopyGoalRow("Smart adjustment", calibrationState.isEnabled ? "On" : "Off", isOn: calibrationState.isEnabled, opens: .adjustment)
        }
        canopyGoalRow("Calories you burn", burnedCaloriesToday.formatted(), opens: .burned)
    }

    private var canopySaveUpSummary: String {
        guard let plan = saveUpPlan else { return "Off" }
        let change = plan.change(on: todayDayIdentifier)
        // Once it has begun, what matters is today's part.
        if plan.hasBegun(on: todayDayIdentifier) { return change == 0 ? "On" : "\(abs(change).formatted()) \(change > 0 ? "more" : "less") today" }
        let days = plan.days.count == 1 ? CanopySaveUpPage.weekday(plan.days[0], .abbreviated) : "\(plan.days.count) days"
        return "\(plan.total.formatted()) for \(days)"
    }

    private var canopyBalanceSummary: String {
        guard calorieBalanceState.isEnabled else { return "Off" }
        if breakPlan != nil { return "Paused" }
        let daily = calorieBalanceDailyAdjustmentCalories
        guard daily != 0 else { return "On" }
        return "\(abs(daily)) \(daily > 0 ? "less" : "more") a day"
    }

    // MARK: - Nutrients

    @ViewBuilder
    private var canopyNutrientGoals: some View {
        CanopyStackingRow {
            CanopySectionTitle(title: "Nutrients")
            Button("Choose") { canopy.goalSheet = .nutrientList }
                .canopyTap(.borderless)
                .foregroundStyle(Canopy.accent)
                .accessibilityLabel("Choose nutrients")
        }
        .listRowInsets(EdgeInsets(top: 20, leading: 20, bottom: 6, trailing: 20))
        .listRowSeparator(.hidden)
        if trackedNutrientKeys.isEmpty {
            canopyNote("None tracked. Tap Choose to add some.")
        }
        canopyNutrientGoalList { key in
            dismissKeyboard()
            canopy.goalSheet = .nutrient(key)
        }
        if !shouldDeferCalorieDisplay, !isMissingGoalDetails, canopySuggestedGoals.isWorthOffering {
            Button("Suggested goals") {
                dismissKeyboard()
                canopy.goalSheet = .suggestedGoals
            }
            .canopyTap(.borderless)
            .foregroundStyle(Canopy.accent)
            .frame(maxWidth: .infinity, minHeight: 30)
            .listRowSeparator(.hidden)
        }
    }

    private var canopySuggestedGoals: CanopySuggestedGoals {
        CanopySuggestedGoals(suggestedMacros(for: resolvedBMRProfile), keys: trackedNutrientKeys, goals: nutrientGoals)
    }

    /// Someone who set protein per pound keeps it that way, at the rate that gives the suggested goal.
    private func suggestedProteinRate(_ suggested: CanopySuggestedGoals) -> Int? {
        guard proteinPerPound > 0, let weight = proteinGoalWeight,
              let protein = suggested.changes.first(where: { $0.id == ProteinByWeight.nutrientKey }) else { return nil }
        return ProteinByWeight.rate(goal: protein.new, pounds: weight.pounds)
    }

    private func useCanopySuggestedGoals(_ suggested: CanopySuggestedGoals) {
        // Without a weight to follow, the old rate would only bring the old goal back.
        if suggested.changes(ProteinByWeight.nutrientKey) { proteinPerPound = suggestedProteinRate(suggested) ?? 0 }
        withAnimation(.snappy) {
            for change in suggested.changes { nutrientGoals[change.id] = change.new }
        }
    }

    /// - Parameter onOpen: Nil where they can't be changed.
    private func canopyNutrientGoalList(onOpen: ((String) -> Void)?) -> some View {
        CanopyNutrientGoalList(goals: trackedNutrientKeys.map { key in
            let nutrient = NutrientCatalog.definition(for: key)
            return .init(
                key: key,
                name: nutrient.name,
                amount: (nutrientGoals[key] ?? nutrient.defaultGoal).formatted(),
                unit: nutrient.unit,
                detail: key == ProteinByWeight.nutrientKey && proteinPerPound > 0 ? ProteinByWeight.text(proteinPerPound) : nil
            )
        }, onOpen: onOpen)
    }

    var canopyNutrientPicker: some View {
        CanopyNutrientPicker(nutrients: availableNutrients, trackedKeys: $trackedNutrientKeys)
    }

    // MARK: - Saving up

    /// Nil once its days have passed and are paid for, and for a fixed goal, which nothing changes.
    var saveUpPlan: SaveUpPlan? {
        guard caloriePlanningMode == .weightGoal || goalType != .fixed,
              let plan = SaveUpPlan(data: storedSaveUpPlanData), plan.isActive(on: todayDayIdentifier) else { return nil }
        return plan
    }

    private func setSaveUpPlan(_ plan: SaveUpPlan?) {
        storedSaveUpPlanData = plan.flatMap { StableJSON.string($0) } ?? ""
        refreshTodayCalorieArchiveAfterBalanceChange()
        pushWatchSnapshot()
    }

    // MARK: - Taking a break

    private var canopyBreakSheet: some View {
        var settings = calorieGoalSettings
        settings.breakPlan = BreakPlan(firstDay: todayDayIdentifier, lastDay: todayDayIdentifier)
        let burned = burnedCaloriesToday
        let goal = settings.goal(burned: burned, on: todayDayIdentifier, balance: calorieBalanceState)
        return CanopySheet(closesWithDone: true) {
            CanopyBreakPage(
                plan: breakPlan,
                goal: shouldDeferCalorieDisplay ? nil : goal,
                isBurn: goal == burned,
                today: todayDayIdentifier,
                // Today only counts once it's over, since the rest of it hasn't been eaten yet.
                over: max(breakOver(before: todayDayIdentifier) + max(totalCalories - goal, 0), 0),
                usualGoal: { canopyUsualGoal(on: $0, "burned") },
                onSave: setBreakPlan
            )
        }
    }

    private func canopyBreakNote(_ plan: BreakPlan) -> some View {
        let next = CalorieModelEngine.dayIdentifier(after: plan.lastDay) ?? plan.lastDay
        return VStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(Canopy.accent)
                .accessibilityHidden(true)
            Text(plan.note(on: todayDayIdentifier))
                .font(.headline)
                .foregroundStyle(Canopy.ink)
            Text("Then back to \(canopyUsualGoal(on: next, "what you burn", inSentence: true)).")
                .font(.subheadline)
                .foregroundStyle(Canopy.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    /// The goal without a break, such as "400 calorie deficit" or "losing 1 lb a week".
    private func canopyUsualGoal(on day: String, _ burned: String, inSentence: Bool = false) -> String {
        if caloriePlanningMode == .weightGoal {
            let change = canopyPlannedWeeklyChange
            guard abs(change) >= 0.001 else { return burned }
            guard canopyKnownWeeklyPounds != nil else { return change < 0 ? "losing weight" : "gaining weight" }
            let pounds = abs(change).formatted(.number.precision(.fractionLength(0...2)))
            return "\(change < 0 ? "losing" : "gaining") \(pounds) lb a week"
        }
        var settings = calorieGoalSettings
        settings.breakPlan = nil
        let amount = settings.plannedAmount(on: day)
        guard amount != 0 else { return burned }
        return "\(inSentence ? "your " : "")\(amount.formatted()) calorie \(goalType == .surplus ? "surplus" : "deficit")"
    }

    private func setBreakPlan(_ plan: BreakPlan?) {
        // A day that has ended still counts the way it was tracked.
        if isDayRolloverPending { applyCentralTimeTransitions(forceMenuReload: false) }
        storedBreakPlanData = plan.flatMap { StableJSON.string($0) } ?? ""
        settleBreak()
        refreshTodayCalorieArchiveAfterBalanceChange()
        pushWatchSnapshot()
    }

    // MARK: - Balancing

    private var canopyBalancing: some View {
        let shown = displayedCalorieGoal
        return CanopyBalancePage(
            balance: calorieBalanceState.remainingBalanceCalories,
            isOn: Binding(
                get: { calorieBalanceState.isEnabled },
                set: { newValue in
                    calorieBalanceState.isEnabled = newValue
                    saveCalorieBalanceState()
                    refreshTodayCalorieArchiveAfterBalanceChange()
                }
            ),
            countsOverGoal: Binding(
                get: { calorieBalanceState.countsOverGoal },
                set: { newValue in
                    // A day that has ended still counts the way it was tracked.
                    if isDayRolloverPending { applyCentralTimeTransitions(forceMenuReload: false) }
                    calorieBalanceState.countsOverGoal = newValue
                    saveCalorieBalanceState()
                    refreshTodayCalorieArchiveAfterBalanceChange()
                }
            ),
            plainGoal: shown.map { $0 + calorieBalanceDailyAdjustmentCalories },
            isCutting: goalTypeForDay(todayDayIdentifier) == .deficit,
            dropped: calorieBalanceState.droppedBalanceCalories,
            today: CalorieModelEngine.date(fromDayIdentifier: todayDayIdentifier) ?? Date(),
            onLetGo: letGoOfCanopyBalance
        )
    }

    /// Keeps this much of the balance, and returns what puts the rest back.
    private func letGoOfCanopyBalance(keeping magnitude: Int) -> () -> Void {
        let before = calorieBalanceState
        let otherBefore = adjustmentLedger.otherBalance
        calorieBalanceState.droppedBalanceCalories = 0
        adjustCalorieBalance(to: magnitude)
        let released = before.remainingBalanceCalories - calorieBalanceState.remainingBalanceCalories
        let otherReleased = adjustmentLedger.otherBalance?.remainingBalanceCalories
        return {
            // Added back rather than restored, in case a day was counted in between.
            calorieBalanceState.remainingBalanceCalories = CalorieBalanceState.cappedBalance(
                calorieBalanceState.remainingBalanceCalories + released
            ).balance
            calorieBalanceState.droppedBalanceCalories += before.droppedBalanceCalories
            if let otherBefore, let otherReleased {
                updateAdjustmentLedger {
                    guard var other = $0.otherBalance else { return }
                    other.remainingBalanceCalories = CalorieBalanceState.cappedBalance(
                        other.remainingBalanceCalories + otherBefore.remainingBalanceCalories - otherReleased
                    ).balance
                    $0.otherBalance = other
                }
            }
            saveCalorieBalanceState()
            refreshTodayCalorieArchiveAfterBalanceChange()
        }
    }
}

/// The nutrient goals as a compact block. Accessibility text sizes get a full row for each.
private struct CanopyNutrientGoalList: View {
    struct Goal: Identifiable {
        let key: String
        let name: String
        let amount: String
        let unit: String
        /// What the goal is worked out from. Read aloud, and shown in the full rows but not the boxes, which stay the same height.
        let detail: String?
        var id: String { key }
    }

    let goals: [Goal]
    /// Nil where they can't be changed.
    let onOpen: ((String) -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Three across, ending in twos rather than leaving one alone.
    private var lines: [[Goal]] {
        var rest = goals[...]
        var lines: [[Goal]] = []
        while !rest.isEmpty {
            let count = rest.count == 4 ? 2 : min(3, rest.count)
            lines.append(Array(rest.prefix(count)))
            rest = rest.dropFirst(count)
        }
        return lines
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            ForEach(goals) { goal in
                if let onOpen {
                    Button { onOpen(goal.key) } label: { row(goal) }
                        .canopyTap(.plain)
                } else {
                    row(goal)
                }
            }
        } else if !goals.isEmpty {
            VStack(spacing: 8) {
                ForEach(lines, id: \.first?.key) { line in
                    HStack(spacing: 8) {
                        ForEach(line) { tile($0) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 10, trailing: 20))
            .listRowSeparator(.hidden)
        }
    }

    private func row(_ goal: Goal) -> some View {
        CanopyRow(title: goal.name, subtitle: goal.detail, value: "\(goal.amount) \(goal.unit)", showsChevron: onOpen != nil) { EmptyView() }
    }

    @ViewBuilder
    private func tile(_ goal: Goal) -> some View {
        if let onOpen {
            Button { onOpen(goal.key) } label: { box(goal) }
                .canopyTap(.plain)
                .modifier(TileLabel(goal: goal))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onOpen(goal.key) }
        } else {
            box(goal).modifier(TileLabel(goal: goal))
        }
    }

    private struct TileLabel: ViewModifier {
        let goal: Goal

        func body(content: Content) -> some View {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(goal.name)
                .accessibilityValue(["\(goal.amount) \(goal.unit)", goal.detail].compactMap(\.self).joined(separator: ", "))
        }
    }

    private func box(_ goal: Goal) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(Canopy.nutrient(goal.key)).frame(width: 7, height: 7)
                Text(goal.name).font(.subheadline).foregroundStyle(Canopy.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(goal.amount).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Canopy.ink)
                Text(goal.unit).font(.subheadline).foregroundStyle(Canopy.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Canopy.fill, in: .rect(cornerRadius: 16))
        .contentShape(.rect)
    }
}

/// A goal to type, step or drag. Saves when the ruler stops or typing ends, since every save
/// also rewrites the day's archive and the widgets.
struct CanopyGoalAmount: View {
    let title: String
    let unit: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var allowsDecimals = false
    var spacing: CGFloat = 11
    /// The unsaved number while it changes, then nil.
    var onPreview: (Double?) -> Void = { _ in }

    @State private var draft: Double
    @State private var text: String
    @State private var pendingSave: Task<Void, Never>?
    @FocusState private var isTyping: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isInCanopyAmountSheet) private var isInSheet

    init(
        title: String,
        unit: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        allowsDecimals: Bool = false,
        spacing: CGFloat = 11,
        onPreview: @escaping (Double?) -> Void = { _ in }
    ) {
        self.title = title
        self.unit = unit
        _value = value
        self.range = range
        self.step = step
        self.allowsDecimals = allowsDecimals
        self.spacing = spacing
        self.onPreview = onPreview
        _draft = State(initialValue: value.wrappedValue)
        _text = State(initialValue: Self.plain(value.wrappedValue))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                CanopyUsualTextOnly { nudgeButton("Less", "minus", by: -1) }
                VStack(spacing: 0) {
                    TextField("0", text: $text)
                        .canopyBigNumber(42)
                        .monospacedDigit()
                        .keyboardType(allowsDecimals ? .decimalPad : .numberPad)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Canopy.ink)
                        .focused($isTyping)
                        .accessibilityLabel(title)
                    if !typeSize.isAccessibilitySize { unitText }
                }
                .frame(maxWidth: .infinity)
                CanopyUsualTextOnly { nudgeButton("More", "plus", by: 1) }
            }
            if typeSize.isAccessibilitySize {
                unitText
                CanopyLargeNudges { largeNudge("Less", "minus", by: -1) } plus: { largeNudge("More", "plus", by: 1) }
            } else {
                CanopyRuler(
                    value: Binding(get: { draft }, set: { isTyping = false; change(to: $0) }),
                    mark: step,
                    top: range.upperBound,
                    first: Int(range.lowerBound / step),
                    lowest: range.lowerBound > 0 ? 1 : 0,
                    spacing: spacing,
                    onRest: { if !isTyping { save() } }
                )
            }
        }
        .onChange(of: value) { _, new in
            guard new != draft else { return }
            draft = new
            text = Self.plain(new)
        }
        .onChange(of: text) { _, new in
            guard isTyping, let typed = parsed(new), range.contains(typed), typed != draft else { return }
            draft = typed
            onPreview(typed)
        }
        .onChange(of: isTyping) { _, typing in
            if typing {
                pendingSave?.cancel()
                selectNumber()
            } else {
                if let typed = parsed(text) { draft = clamped(typed) }
                if isInSheet { saveOnceSettled() } else { save() }
            }
        }
        // Closing the sheet mid-change keeps the change.
        .onDisappear { save() }
    }

    private var unitText: some View {
        Text(unit)
            .font(.subheadline)
            .foregroundStyle(Canopy.secondary)
            .multilineTextAlignment(.center)
    }

    private func change(to new: Double) {
        pendingSave?.cancel()
        draft = clamped(new)
        text = Self.plain(draft)
        onPreview(draft)
    }

    /// Saving redraws the whole app, which made the sheet stutter as it slid away. If it is closing, it is gone by then
    /// and has already saved.
    private func saveOnceSettled() {
        text = Self.plain(draft)
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { save() }
        }
    }

    private func save() {
        pendingSave?.cancel()
        text = Self.plain(draft)
        if draft != value { value = draft }
        onPreview(nil)
    }

    /// To the next mark, so a typed 152 goes to 155 or 150.
    private func nudge(by direction: Double) {
        isTyping = false
        let marks = draft / step
        let next = direction > 0 ? (marks + 0.001).rounded(.down) + 1 : (marks - 0.001).rounded(.up) - 1
        change(to: max(next * step, range.lowerBound > 0 ? step : 0))
        save()
        Haptics.selection()
    }

    private func largeNudge(_ label: String, _ symbol: String, by direction: Double) -> some View {
        Button { nudge(by: direction) } label: { CanopyLargeNudges<EmptyView, EmptyView>.symbol(symbol) }
            .accessibilityLabel("\(label), \(title)")
    }

    private func nudgeButton(_ label: String, _ symbol: String, by direction: Double) -> some View {
        Button { nudge(by: direction) } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel("\(label), \(title)")
    }

    private func selectNumber() {
        Task {
            // A tap places the cursor after focus arrives.
            try? await Task.sleep(for: .milliseconds(50))
            guard isTyping else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
        }
    }

    private func clamped(_ number: Double) -> Double {
        let number = allowsDecimals ? (number * 100).rounded() / 100 : number.rounded()
        return min(max(number, range.lowerBound), range.upperBound)
    }

    private static func plain(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }

    private func parsed(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}

/// Sets a goal while the number is typed, resting on the keyboard and saying what is being set.
private struct CanopyGoalTypingBar: ViewModifier {
    let title: String
    /// Off while a sheet is up, whose keyboard isn't this page's.
    let isEnabled: Bool

    @State private var isKeyboardUp = false

    func body(content: Content) -> some View {
        content
            .safeAreaBar(edge: .bottom) {
                if isKeyboardUp, isEnabled {
                    CanopyTypingButton(title: title) { CanopyKeyboard.hide() }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 8)
                        .transition(.opacity)
                }
            }
            // The keyboard of a sheet doesn't count. It is still up as the sheet starts to close, so the button flashed.
            .onKeyboardChange { isUp in withAnimation(.snappy) { isKeyboardUp = isUp && isEnabled } }
            .onChange(of: isEnabled) { if !isEnabled { isKeyboardUp = false } }
    }
}
