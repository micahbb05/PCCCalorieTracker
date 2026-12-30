import SwiftUI

/// Protein, carbs and fat goals that differ from the ones setup would suggest today.
struct CanopySuggestedGoals: Equatable {
    struct Change: Equatable, Identifiable {
        let nutrient: NutrientDefinition
        let old: Int
        let new: Int
        var id: String { nutrient.key }
    }

    let changes: [Change]

    /// `keys` are the tracked ones. Others have no suggestion, or aren't shown.
    init(_ suggested: SuggestedMacros, keys: [String], goals: [String: Int]) {
        changes = keys.compactMap { key in
            guard let new = suggested.goal(for: key) else { return nil }
            let nutrient = NutrientCatalog.definition(for: key), old = goals[key] ?? nutrient.defaultGoal
            return old == new ? nil : Change(nutrient: nutrient, old: old, new: new)
        }
    }

    /// Suggestions move a few grams as the app learns what someone burns, which isn't worth offering.
    var isWorthOffering: Bool { changes.contains { abs($0.new - $0.old) >= 10 } }

    func changes(_ key: String) -> Bool { changes.contains { $0.id == key } }
}

/// Shows what would change before anything does.
struct CanopySuggestedGoalsPage: View {
    let suggested: CanopySuggestedGoals
    /// The new rate when protein follows body weight, which it keeps doing.
    let proteinRate: Int?
    let onUse: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Group {
                Text("Based on your weight and your calorie goal.")
                    .foregroundStyle(Canopy.secondary)
                    .listRowSeparator(.hidden)
                ForEach(suggested.changes) { change in
                    CanopyStackingRow {
                        Text(change.nutrient.name).foregroundStyle(Canopy.ink)
                        CanopyRowSpacer(minLength: 12)
                        HStack(spacing: 8) {
                            Text("\(change.old.formatted()) \(change.nutrient.unit)").foregroundStyle(Canopy.secondary)
                            Image(systemName: "arrow.right").font(.footnote.weight(.semibold)).foregroundStyle(Canopy.secondary)
                            Text("\(change.new.formatted()) \(change.nutrient.unit)").fontWeight(.semibold).foregroundStyle(Canopy.ink)
                        }
                        .monospacedDigit()
                    }
                    .frame(minHeight: 30)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(change.nutrient.name), from \(change.old) to \(change.new) \(change.nutrient.unit)")
                }
                if let proteinRate {
                    Text("Protein will still follow your weight, at \(ProteinByWeight.text(proteinRate)).")
                        .font(.footnote)
                        .foregroundStyle(Canopy.secondary)
                        .listRowSeparator(.hidden)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Canopy.glassLine)
            .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("Suggested goals")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: "Use these") {
                onUse()
                Haptics.notification(.success)
                dismiss()
            }
        }
    }
}
