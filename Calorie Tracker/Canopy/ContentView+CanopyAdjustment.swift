import SwiftUI

/// Smart adjustment: the average it works with, whether it learns, and days it shouldn't learn from.
extension ContentView {
    var canopySmartAdjustment: some View {
        CanopyScreen(title: "Smart adjustment") {
            CanopyAdjustmentDial(
                averageBurned: canopyAverageInUse, standard: canopyStandardAverage, learned: canopyLearnedAverage,
                isOn: calibrationState.isEnabled, caption: canopyDialCaption
            )
        } rows: {
            canopyAdjustmentRows
        }
    }

    private var canopyIsSameEveryDay: Bool { caloriePlanningMode == .weightGoal }

    private var canopyAverageInUse: Int { canopyIsSameEveryDay ? resolvedAdaptiveTDEECalories : averageBurned }

    private var canopyStandardAverage: Int { canopyIsSameEveryDay ? Int(usualActivityBurn.rounded()) : averageBurnedByStandard }

    /// Another device works it out and sends only the result.
    private var canopyLearnsHere: Bool { canopyIsSameEveryDay ? !shouldUseSyncedPrimaryHealthSource : canChooseAdjustmentMode }

    /// Days of food and weigh-ins behind what was learned.
    private var canopyLearnedFrom: (foodDays: Int, weighIns: Int)? {
        guard canopyLearnsHere else { return nil }
        if canopyIsSameEveryDay {
            guard weightGoalState.learnedBurnCalories != nil else { return nil }
            return (weightGoalState.qualifyingIntakeDays, weightGoalState.qualifyingWeighIns)
        }
        return adjustmentLedger.estimate.map { ($0.foodDays, $0.weighIns) }
    }

    @ViewBuilder
    private var canopyAdjustmentRows: some View {
        Toggle(isOn: Binding(
            get: { calibrationState.isEnabled },
            set: { newValue in
                calibrationState.isEnabled = newValue
                saveCalibrationState()
                if canopyIsSameEveryDay { evaluateAdaptiveWeightGoal(referenceDate: Date()) }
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
        if let estimate = canopyLearnedFrom {
            CanopyRow(title: "Days of food", value: estimate.foodDays.formatted())
            CanopyRow(
                title: "Weigh-ins",
                subtitle: estimate.weighIns < 8 ? "3 a week narrows the range" : nil,
                value: estimate.weighIns.formatted()
            )
        }
        if calibrationState.isEnabled, canopyLearnsHere {
            NavigationLink {
                canopyAdjustmentDays
            } label: {
                LabeledContent {
                    let count = Set(adjustmentLedger.wrongFoodDays + adjustmentLedger.weightShiftDays).count
                    if count > 0 { Text(count.formatted()) }
                } label: {
                    Text("Mark unusual days").foregroundStyle(Canopy.ink)
                }
            }
        }
    }

    private var canopyLearnedAverage: CanopyAdjustmentDial.Learned? {
        if canopyIsSameEveryDay {
            guard canopyLearnsHere, let average = weightGoalState.learnedBurnCalories,
                  let margin = weightGoalState.learnedBurnMargin else { return nil }
            return .init(average: average, margin: margin)
        }
        guard canChooseAdjustmentMode, adjustmentLedger.mode == .learned,
              let estimate = adjustmentLedger.estimate, let average = averageBurnedByLearned else { return nil }
        return .init(average: average, margin: estimate.margin)
    }

    private var canopyDialCaption: String {
        guard calibrationState.isEnabled else { return "Standard estimate" }
        // Another device works it out and sends only the result.
        guard canopyLearnsHere else { return "calories a day" }
        guard canopyIsSameEveryDay || adjustmentLedger.mode == .learned else { return "From your weigh-ins" }
        guard canopyLearnedAverage != nil else { return "Starting estimate" }
        let difference = canopyAverageInUse - canopyStandardAverage
        guard difference != 0 else { return "Same as standard" }
        return "\(abs(difference).formatted()) \(difference < 0 ? "less" : "more") than standard"
    }

    private var canopyAdjustmentText: String {
        if calibrationState.isEnabled {
            if canopyLearnedFrom == nil { return "Log your food and weigh in to make this fit you." }
            return canopyIsSameEveryDay ? "Learns from your food and weight." : "Learns from your food, weight, and activity."
        }
        if let learned = canopyLearnedAverage {
            return "Turn on to use what your weight shows, about \(learned.average.formatted()) a day."
        }
        return "Turn on to learn from your food and weight."
    }

    private var canopyAdjustmentDays: some View {
        let days = trailingDayIdentifiers(endingAt: Date(), count: 60, endingOffsetDays: 1).reversed()
        let pounds = Dictionary(
            healthWeighIns.map { ($0.dayIdentifier, $0.representativePounds) }, uniquingKeysWith: { _, last in last }
        )
        return List {
            Group {
                canopyNote("Wrong food leaves out what you logged that day. Weight change is for the first day a jump that isn't fat shows on the scale, like starting creatine.")
                ForEach(Array(days), id: \.self) { day in
                    canopyAdjustmentDay(day, pounds: pounds[day])
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Canopy.glassLine)
            .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .navigationTitle("Unusual days")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func canopyAdjustmentDay(_ day: String, pounds: Double?) -> some View {
        let isWrongFood = adjustmentLedger.wrongFoodDays.contains(day)
        let isWeightShift = adjustmentLedger.weightShiftDays.contains(day)
        let calories = dailyCalories(for: day)
        let details = [
            calories > 0 ? "\(calories.formatted()) cal" : "No food",
            pounds.map { "\($0.formatted(.number.precision(.fractionLength(1)))) lb" }
        ].compactMap { $0 }
        let marks = [isWrongFood ? "Wrong food" : nil, isWeightShift ? "Weight change" : nil].compactMap { $0 }
        return Menu {
            Toggle("Wrong food", isOn: Binding(
                get: { isWrongFood }, set: { _ in toggleAdjustmentDay(day, in: \.wrongFoodDays) }
            ))
            Toggle("Weight change that isn't fat", isOn: Binding(
                get: { isWeightShift }, set: { _ in toggleAdjustmentDay(day, in: \.weightShiftDays) }
            ))
        } label: {
            CanopyRow(
                title: CalorieModelEngine.date(fromDayIdentifier: day)?
                    .formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) ?? day,
                subtitle: details.joined(separator: ", "),
                value: marks.isEmpty ? "Mark" : marks.joined(separator: ", ")
            )
        }
        .canopyTap(.plain)
    }
}
