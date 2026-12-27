import SwiftUI

/// Sets protein as a fixed number of grams, or as grams per pound of body weight.
struct CanopyProteinGoal: View {
    /// What the goal goes by. Nil when no weight is known, which leaves only a fixed goal.
    struct Weight {
        let pounds: Double
        /// From weigh-ins, not body details.
        let isTrend: Bool
    }

    let nutrient: NutrientDefinition
    @Binding var goal: Int
    /// See `ProteinByWeight`. Zero for a fixed goal.
    @Binding var rate: Int
    let weight: Weight?

    /// Grams per pound while it is being changed.
    @State private var preview: Double?

    private var goals: ClosedRange<Int> { nutrient.minGoal...nutrient.maxGoal }

    var body: some View {
        if let weight {
            Picker("Set protein by", selection: isPerPound(weight)) {
                Text("Fixed").tag(false)
                Text("Per pound").tag(true)
            }
            .canopySegmented()
            .labelsHidden()
            .sensoryFeedback(.selection, trigger: rate > 0)
            .listRowSeparator(.hidden)
        }
        if rate > 0, let weight {
            CanopyGoalAmount(
                title: "Grams per pound", unit: "grams per pound",
                value: Binding(
                    // As shown, so the first tap on + moves 0.838 to 0.85, not to the 0.84 already on screen.
                    get: { (Double(rate) / 10).rounded() / 100 },
                    set: { new in
                        // Leaving the screen saves late, when the goal may be fixed again.
                        guard rate > 0 else { return }
                        rate = ProteinByWeight.rate(gramsPerPound: new)
                        goal = ProteinByWeight.goal(rate: rate, pounds: weight.pounds, in: goals)
                    }
                ),
                range: Double(ProteinByWeight.range.lowerBound) / 1000...Double(ProteinByWeight.range.upperBound) / 1000,
                step: 0.01, allowsDecimals: true, onPreview: { preview = $0 }
            )
            .listRowSeparator(.hidden)
            CanopyRow(
                title: "At \(Int(weight.pounds.rounded())) lb",
                subtitle: weight.isTrend ? "From your weight trend" : "From your body details",
                value: "\(shownGoal(weight).formatted()) \(nutrient.unit) a day"
            )
            .listRowSeparator(.hidden)
        } else {
            CanopyGoalAmount(
                title: nutrient.name, unit: "\(nutrient.unit) a day",
                value: Binding(get: { Double(goal) }, set: { if rate == 0 || self.weight == nil { rate = 0; goal = Int($0.rounded()) } }),
                range: Double(nutrient.minGoal)...Double(nutrient.maxGoal), step: Double(nutrient.step)
            )
            .listRowSeparator(.hidden)
        }
    }

    private func shownGoal(_ weight: Weight) -> Int {
        preview.map { ProteinByWeight.goal(rate: ProteinByWeight.rate(gramsPerPound: $0), pounds: weight.pounds, in: goals) } ?? goal
    }

    private func isPerPound(_ weight: Weight) -> Binding<Bool> {
        Binding(get: { rate > 0 }, set: { isOn in
            guard isOn != (rate > 0) else { return }
            preview = nil
            withAnimation(.snappy) {
                rate = isOn ? ProteinByWeight.rate(goal: goal, pounds: weight.pounds) : 0
                // The same goal as before, unless it was more or less than grams per pound can be.
                if isOn { goal = ProteinByWeight.goal(rate: rate, pounds: weight.pounds, in: goals) }
            }
        })
    }
}

extension ContentView {
    /// Smoothed, so one heavy morning doesn't change the goal. Without weigh-ins, the weight in body details.
    var proteinGoalWeight: CanopyProteinGoal.Weight? {
        if let latest = CanopyWeightTrend.smoothed(healthWeighIns).last {
            return .init(pounds: latest.pounds, isTrend: true)
        }
        // Saved weigh-ins that haven't loaded yet aren't the same as having none.
        guard storedHealthWeighInsData.isEmpty || storedHealthWeighInsData == "[]",
              let pounds = resolvedBMRProfile?.weightPounds, pounds > 0 else { return nil }
        return .init(pounds: Double(pounds), isTrend: false)
    }

    /// Moves the protein goal to match a new weight.
    func followWeightWithProteinGoal() {
        guard AppUI.isCanopy, isCurrentDevicePrimaryHealthSource, proteinPerPound > 0, let weight = proteinGoalWeight else { return }
        let protein = NutrientCatalog.definition(for: ProteinByWeight.nutrientKey)
        guard let goal = nutrientGoals[protein.key] else { return }
        let new = ProteinByWeight.goal(goal, following: weight.pounds, rate: proteinPerPound, in: protein.minGoal...protein.maxGoal)
        if new != goal { nutrientGoals[protein.key] = new }
    }
}
