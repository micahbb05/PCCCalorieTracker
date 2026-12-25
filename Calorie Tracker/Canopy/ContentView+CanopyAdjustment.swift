import SwiftUI

/// Choosing between the two smart adjustment methods, and correcting the learned one.
extension ContentView {
    @ViewBuilder
    var canopyAdjustmentMethods: some View {
        let today = adjustmentLedger.days[todayDayIdentifier]
        CanopySectionTitle(title: "Method", detail: "Burned today")
        canopyAdjustmentMethod(
            .weekly, title: "Weekly", detail: "Compares this week's weight with last week's",
            burned: today?.weekly?.burned
        )
        canopyAdjustmentMethod(
            .learned, title: "Learned", detail: "Uses all your food, weight, and activity",
            burned: today?.learned?.burned
        )
        if adjustmentLedger.learnedAdjustment == nil {
            canopyNote("Learned needs 2 weeks of food and 8 weigh-ins.")
        } else if let first = canopyTrackedSince {
            canopyNote("Both are tracked every day since \(first). Switching changes those days too, as if you had used that method all along.")
        }
        canopyAdjustmentComparison
    }

    private var canopyTrackedSince: String? {
        adjustmentLedger.trackedDays.first
            .flatMap(CalorieModelEngine.date(fromDayIdentifier:))?
            .formatted(.dateTime.month(.wide).day())
    }

    private func canopyAdjustmentMethod(
        _ mode: AdjustmentMode, title: String, detail: String, burned: Int?
    ) -> some View {
        let isSelected = adjustmentLedger.mode == mode
        return Button {
            Haptics.impact(.light)
            setAdjustmentMode(mode)
        } label: {
            HStack(spacing: 12) {
                CanopyRow(title: title, subtitle: detail, value: burned?.formatted() ?? "--")
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Canopy.accent) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .canopyTap(.plain)
        .disabled(mode == .learned && adjustmentLedger.learnedAdjustment == nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var canopyAdjustmentComparison: some View {
        let tracked = adjustmentLedger.trackedDays.filter { $0 < todayDayIdentifier }.count
        if let result = adjustmentComparison {
            CanopySectionTitle(title: "Compared with the scale", detail: "\(result.days) days")
            CanopyRow(title: "Food and scale", subtitle: "Average burned a day", value: result.scale.formatted())
            CanopyRow(title: "Weekly", value: canopyMiss(result.weekly - result.scale))
            CanopyRow(title: "Learned", value: canopyMiss(result.learned - result.scale))
        } else if tracked < AdjustmentLedger.comparisonDays {
            CanopyRow(
                title: "Compared with the scale", subtitle: "Shows which method is closer",
                value: "\(tracked) of \(AdjustmentLedger.comparisonDays) days"
            )
        } else {
            CanopyRow(
                title: "Compared with the scale", subtitle: "Needs more food and weigh-ins, and no marked weight change"
            )
        }
    }

    private func canopyMiss(_ calories: Int) -> String {
        calories == 0 ? "Exact" : "\(abs(calories).formatted()) too \(calories > 0 ? "high" : "low")"
    }

    // MARK: - Corrections

    @ViewBuilder
    var canopyLearnedCorrections: some View {
        CanopySectionTitle(title: "Corrections")
        Toggle(isOn: Binding(
            get: { adjustmentLedger.setBurn != nil },
            set: { setLearnedBurn($0 ? adjustmentLedger.estimate?.averageBurn : nil) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Set it myself")
                Text("Active days still count for more").font(.subheadline).foregroundStyle(Canopy.secondary)
            }
        }
        if let burn = adjustmentLedger.setBurn {
            CanopyAmountRow(
                title: "Average burned", unit: "calories a day",
                value: Binding(get: { Double(burn) }, set: { setLearnedBurn(Int($0.rounded())) }),
                range: 1000...6000, step: 10
            )
        }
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
