import SwiftUI

/// Calories you burn: today's total, a row for each part of it, and the body details behind it.
extension ContentView {

    var canopyBurned: some View {
        let isPlanned = caloriePlanningMode == .weightGoal
        let isWaiting = shouldDeferCalorieDisplay
        let rest = resolvedBMRCalories
        let walking = effectiveActivityCaloriesToday
        let exercise = exerciseCaloriesToday
        return CanopyTypingPage(order: canopyBodyFields, row: { $0 == .inches ? .feet : $0 }) { focus in
            CanopyScreen(title: "Calories you burn") {
                CanopyBurnArc(
                    parts: isWaiting ? [] : [(rest, Canopy.burnRest), (walking, Canopy.arc), (exercise, .white)],
                    value: isWaiting ? nil : burnedCaloriesToday,
                    caption: isPlanned ? weightGoalState.estimateConfidence == .starting ? "on a usual day" : "a day, from your food and weight" : "calories today"
                )
            } rows: {
                if isPlanned {
                    if calibrationState.isEnabled {
                        CanopyRow(
                            title: "Confidence",
                            subtitle: "Log your food and weigh in 3 times a week",
                            value: weightGoalState.estimateConfidence.rawValue
                        )
                    }
                    CanopySectionTitle(
                        title: "Measured today",
                        detail: isWaiting ? nil : (rest + walking + exercise).formatted()
                    )
                }
                CanopyRow("At rest", subtitle: canopyRestDetail, value: rest.formatted(), symbol: "moon")
                if canopyOffersSteps {
                    CanopyStackingRow {
                        CanopyRow("Walking", subtitle: "Connect Apple Health to count your steps", symbol: "figure.walk")
                        Button("Connect") { Task { await askForSteps() } }
                            .font(.subheadline.weight(.semibold))
                            .canopyTap(.glassProminent)
                            .tint(Canopy.button)
                            .disabled(canopy.stepAccess.isAsking)
                            .accessibilityLabel("Connect Apple Health")
                    }
                } else {
                    CanopyRow(
                        "Walking", subtitle: canopyStepsDetail,
                        value: isWaiting ? "--" : walking.formatted(), symbol: "figure.walk"
                    )
                }
                CanopyRow(
                    "Exercise", subtitle: canopyExerciseDetail,
                    value: isWaiting ? "--" : exercise.formatted(), symbol: "dumbbell"
                )
                if effectiveCalibrationOffset != 0 {
                    CanopyRow(
                        canopyAdjustmentTitle(effectiveCalibrationOffset),
                        subtitle: canopyAdjustmentDetail,
                        value: "\(effectiveCalibrationOffset < 0 ? "−" : "+")\(abs(effectiveCalibrationOffset).formatted())",
                        symbol: "slider.horizontal.3"
                    )
                }
                AnyView(canopyBodyDetails(focus))
            }
        }
        .animation(.snappy, value: bmrSourceRaw)
        .task(id: scenePhase) { await lookForSteps() }
    }

    /// Until asked once. After that, the row says where to turn steps on.
    private var canopyOffersSteps: Bool {
        !shouldUseSyncedPrimaryHealthSource && canopy.stepAccess.hasSteps == false && !canopy.stepAccess.isMissing
    }

    // MARK: - What each part is from

    /// Before there's anything to learn from, what's left is the usual digestion and everyday movement.
    private var isBurnLearned: Bool {
        if shouldUseSyncedPrimaryHealthSource { return calibrationState.isEnabled && goalType != .fixed }
        return isLearningBurn && (adjustmentLedger.mode == .weekly || adjustmentLedger.estimate != nil)
    }

    private func canopyAdjustmentTitle(_ calories: Int) -> String {
        if isBurnLearned { return "Smart adjustment" }
        return calories < 0 ? "Adjustment" : "Everything else"
    }

    private var canopyAdjustmentDetail: String {
        isBurnLearned ? "From your food, weight, and activity" : "Digestion and everyday movement, estimated"
    }

    private var canopyRestDetail: String {
        bmrSource == .automatic && resolvedBMRProfile == nil ? "All day, a rough guess" : "All day"
    }

    private var canopyStepsDetail: String? {
        // Another device's steps aren't synced, only the calories from them.
        if shouldUseSyncedPrimaryHealthSource { return nil }
        let steps = stepActivityService.todayStepCount
        if steps > 0 { return "\(steps.formatted()) steps" }
        return canopy.stepAccess.isMissing ? "Turn on steps in the Health app" : nil
    }

    private var canopyExerciseDetail: String? { canopyExerciseDetail(exercises + effectiveTodayHealthWorkouts) }

    func canopyExerciseDetail(_ all: [ExerciseEntry]) -> String? {
        guard let first = all.first else { return nil }
        guard all.count == 1 else { return "\(all.count) workouts" }
        return first.durationMinutes > 0 ? "\(first.displayTitle), \(first.durationMinutes) min" : first.displayTitle
    }

    // MARK: - Body details

    /// The boxes in the order Next goes through them.
    private var canopyBodyFields: [CanopyBodyField] {
        switch bmrSource {
        case .automatic: []
        case .bodyDetails: [.age, .feet, .inches, .weight]
        case .manual: [.resting]
        }
    }

    @ViewBuilder
    private func canopyBodyDetails(_ focus: FocusState<CanopyBodyField?>.Binding) -> some View {
        CanopySectionTitle(title: "Body details")
        Picker("Where body details come from", selection: Binding(
            get: { bmrSourceRaw },
            set: { newValue in
                dismissKeyboard()
                if newValue == BMRSource.bodyDetails.rawValue, storedManualProfileAge == 0 { fillCanopyBodyDetails() }
                bmrSourceRaw = newValue
            }
        )) {
            Text("Health").tag(BMRSource.automatic.rawValue)
            Text("My details").tag(BMRSource.bodyDetails.rawValue)
            Text("My number").tag(BMRSource.manual.rawValue)
        }
        .canopySegmented()
        .labelsHidden()
        .sensoryFeedback(.selection, trigger: bmrSourceRaw)
        .listRowSeparator(.hidden)
        switch bmrSource {
        case .automatic: canopyHealthDetails
        case .bodyDetails: canopyOwnDetails(focus)
        case .manual:
            canopyDetailField("Burned at rest", "cal", Binding(
                get: { manualBMRCalories },
                // Zero is an emptied box, which keeps the last number.
                set: { if $0 > 0 { storedManualBMRCalories = min(max($0, 800), 4000) } }
            ), focus, .resting)
            canopyNote("Use this if you know your measured BMR.")
        }
    }

    @ViewBuilder
    private var canopyHealthDetails: some View {
        if let profile = effectiveHealthProfile {
            CanopyRow(title: "Age and sex", value: "\(profile.bmrProfile.age), \(profile.bmrProfile.sex.title.lowercased())")
            CanopyRow(title: "Height", value: profile.heightDisplay)
            CanopyRow(title: "Weight", value: profile.weightDisplay)
            if isUsingSyncedHealthFallback { canopyNote("Synced from your iPhone.") }
        } else {
            canopyNote("Apple Health doesn't have a complete profile. Allow access, or enter your details instead.")
        }
        if healthKitService.authorizationState != .connected || effectiveHealthProfile == nil {
            Button {
                Task { await requestUnifiedHealthAccessAndRefresh() }
            } label: {
                Text(healthKitService.authorizationState == .connected ? "Refresh Apple Health" : "Connect Apple Health")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .canopyTap(.glassProminent)
            .tint(Canopy.button)
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private func canopyOwnDetails(_ focus: FocusState<CanopyBodyField?>.Binding) -> some View {
        canopyDetailField("Age", "", $storedManualProfileAge, focus, .age)
        CanopyStackingRow {
            Text("Sex").font(.body.weight(.medium)).foregroundStyle(Canopy.ink)
            CanopyRowSpacer()
            Picker("Sex", selection: $storedManualProfileSexRaw) {
                ForEach(BMRSex.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .labelsHidden()
        }
        CanopyStackingRow(spacing: 8) {
            Text("Height").font(.body.weight(.medium)).foregroundStyle(Canopy.ink)
            CanopyRowSpacer(minLength: 8)
            canopyDetailBox("Height, feet", "ft", $storedManualProfileHeightFeet, focus, .feet, width: 48)
            canopyDetailBox("Height, inches", "in", $storedManualProfileHeightInches, focus, .inches, width: 48, isBlank: storedManualProfileHeightFeet == 0 && storedManualProfileHeightInches == 0)
        }
        .id(CanopyBodyField.feet)
        // No height starts with two digits of feet, so move straight on.
        .onChange(of: storedManualProfileHeightFeet) { _, feet in
            if focus.wrappedValue == .feet, (3...8).contains(feet) { focus.wrappedValue = .inches }
        }
        canopyDetailField("Weight", "lb", $storedManualProfileWeightPounds, focus, .weight)
        if let note = CanopyBodyNote.note(
            age: storedManualProfileAge, feet: storedManualProfileHeightFeet,
            inches: storedManualProfileHeightInches, weight: storedManualProfileWeightPounds
        ) {
            Text(note.text)
                .font(.subheadline)
                .foregroundStyle(note.isProblem ? .red : Canopy.secondary)
                .listRowSeparator(.hidden)
        }
    }

    private func canopyDetailField(
        _ title: String, _ unit: String, _ value: Binding<Int>,
        _ focus: FocusState<CanopyBodyField?>.Binding, _ field: CanopyBodyField
    ) -> some View {
        CanopyStackingRow(spacing: 8) {
            Text(title).font(.body.weight(.medium)).foregroundStyle(Canopy.ink)
            CanopyRowSpacer(minLength: 8)
            canopyDetailBox(title, unit, value, focus, field, width: 76)
        }
        .id(field)
    }

    private func canopyDetailBox(
        _ label: String, _ unit: String, _ value: Binding<Int>,
        _ focus: FocusState<CanopyBodyField?>.Binding, _ field: CanopyBodyField, width: CGFloat, isBlank: Bool? = nil
    ) -> some View {
        // Nothing entered yet is saved as zero, which would read as an answer.
        let shown = Binding<Int?>(
            get: { isBlank ?? (value.wrappedValue == 0) ? nil : value.wrappedValue },
            set: { value.wrappedValue = $0 ?? 0 }
        )
        return HStack(spacing: 6) {
            TextField("–", value: shown, format: .number.grouping(.never))
                .keyboardType(.numberPad)
                .focused(focus, equals: field)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .foregroundStyle(Canopy.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(minWidth: width)
                .fixedSize(horizontal: true, vertical: false)
                .background(Canopy.fill, in: .rect(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Canopy.accent, lineWidth: 2)
                        .opacity(focus.wrappedValue == field ? 1 : 0)
                }
                .accessibilityLabel(label)
            if !unit.isEmpty { Text(unit).foregroundStyle(Canopy.secondary) }
        }
    }

    private func fillCanopyBodyDetails() {
        guard let profile = effectiveHealthProfile?.bmrProfile else { return }
        storedManualProfileAge = profile.age
        storedManualProfileHeightFeet = profile.heightFeet
        storedManualProfileHeightInches = profile.heightInches
        storedManualProfileWeightPounds = profile.weightPounds
        storedManualProfileSexRaw = profile.sex.rawValue
    }
}

/// What to say under the body details: what is missing, or what was typed wrong.
enum CanopyBodyNote {
    static func note(age: Int, feet: Int, inches: Int, weight: Int) -> (text: String, isProblem: Bool)? {
        let hasHeight = feet != 0 || inches != 0
        if age != 0, !(13...100).contains(age) { return ("Enter an age from 13 to 100.", true) }
        if hasHeight, !(3...8).contains(feet) || !(0...11).contains(inches) {
            return ("Enter a height from 3 ft to 8 ft 11 in.", true)
        }
        if weight != 0, !(60...700).contains(weight) { return ("Enter a weight from 60 to 700 lb.", true) }
        let missing = [age == 0 ? "age" : nil, hasHeight ? nil : "height", weight == 0 ? "weight" : nil].compactMap(\.self)
        return missing.isEmpty ? nil : ("Add your \(missing.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))).", false)
    }
}

/// A day's arc, split into what the calories were burned on.
struct CanopyBurnArc: View {
    let parts: [(calories: Int, color: Color)]
    let value: Int?
    let caption: String

    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 60
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 6) {
            arc
            if typeSize.isAccessibilitySize {
                Text(caption)
                    .foregroundStyle(Canopy.headSecondary)
                    .canopyCentered()
            }
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.9), value: value)
        .accessibilityElement(children: .combine)
    }

    private var arc: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                CanopyArc().stroke(Canopy.headTrack, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                // From the back, so each part covers the round end of the one after it.
                ForEach(segments.reversed(), id: \.index) { segment in
                    if segment.index < segments.count - 1 {
                        arc(from: segment.start, to: segment.end, Canopy.head, width: 14)
                        arc(from: segment.start, to: max(segment.end - 0.012, segment.start), segment.color, width: 12)
                    } else {
                        arc(from: segment.start, to: segment.end, segment.color, width: 12)
                    }
                }
            }
            .aspectRatio(2, contentMode: .fit)
            .padding(6)
            VStack(spacing: 0) {
                Text(value?.formatted() ?? "--")
                    .font(.system(size: min(numberSize, typeSize.isAccessibilitySize ? 76 : 60), weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: Double(value ?? 0)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !typeSize.isAccessibilitySize {
                    Text(caption)
                        .foregroundStyle(Canopy.headSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 32)
        }
        .frame(maxWidth: 290)
    }

    private var segments: [(index: Int, start: Double, end: Double, color: Color)] {
        let shown = parts.filter { $0.calories > 0 }
        let total = Double(max(shown.reduce(0) { $0 + $1.calories }, 1))
        var start = 0.0
        return shown.enumerated().map { index, part in
            let end = start + Double(part.calories) / total
            defer { start = end }
            return (index, start, end, part.color)
        }
    }

    private func arc(from start: Double, to end: Double, _ color: Color, width: CGFloat) -> some View {
        CanopyArc()
            .trim(from: start, to: min(end, 1))
            .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
    }
}

enum CanopyBodyField: Hashable {
    case age, feet, inches, weight, resting
}
