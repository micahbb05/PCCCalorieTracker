import SwiftUI

/// The page for choosing which nutrients to track, opened from Goals and Settings.
struct CanopyNutrientPicker: View {
    let nutrients: [NutrientDefinition]
    @Binding var trackedKeys: [String]

    var body: some View {
        List {
            CanopyNutrientChoices(nutrients: nutrients, trackedKeys: $trackedKeys)
                .listRowBackground(Canopy.background)
                .listRowSeparatorTint(Canopy.line)
                .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 1)
        .scrollContentBackground(.hidden)
        .background(Canopy.background)
        .navigationTitle("Nutrients")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Rows to check off, grouped so the list is quick to scan. Setup shows the same ones.
struct CanopyNutrientChoices: View {
    let nutrients: [NutrientDefinition]
    @Binding var trackedKeys: [String]

    var isSetup = false

    private enum Group: String, CaseIterable {
        case macros = "Macros"
        case details = "Fiber, sugar and fats"
        case minerals = "Vitamins and minerals"

        init(_ key: String) {
            switch key {
            case "g_protein", "g_carbs", "g_fat": self = .macros
            case "mg_cholesterol": self = .details
            default: self = key.hasPrefix("g_") ? .details : .minerals
            }
        }
    }

    var body: some View {
        ForEach(Group.allCases, id: \.self) { group in
            let members = nutrients.filter { Group($0.key) == group }
            if !members.isEmpty {
                CanopySectionTitle(title: group.rawValue)
                    .padding(.top, isSetup && group != .macros ? 20 : 0)
                    .padding(.bottom, isSetup ? 4 : 0)
                ForEach(members) { row($0, isLast: $0.key == members.last?.key) }
            }
        }
    }

    private func row(_ nutrient: NutrientDefinition, isLast: Bool) -> some View {
        let isTracked = trackedKeys.contains(nutrient.key)
        return Button {
            if isTracked {
                trackedKeys.removeAll { $0 == nutrient.key }
            } else {
                trackedKeys.append(nutrient.key)
            }
            Haptics.selection()
        } label: {
            HStack(spacing: 12) {
                if isSetup {
                    Circle().fill(Canopy.nutrient(nutrient.key)).frame(width: 10, height: 10)
                }
                Text(title(nutrient))
                    .font(.body.weight(.medium))
                    .foregroundStyle(Canopy.ink)
                Spacer(minLength: 8)
                Image(systemName: isTracked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isTracked ? AnyShapeStyle(isSetup ? Canopy.arc : Canopy.accent) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: isSetup ? 44 : nil)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isTracked ? .isSelected : [])
        .listRowSeparator(.hidden, edges: isLast ? .all : .top)
    }

    /// The unit only shows when it is what tells two nutrients apart.
    private func title(_ nutrient: NutrientDefinition) -> String {
        let isRepeated = nutrients.contains { $0.key != nutrient.key && $0.name == nutrient.name }
        return isRepeated ? "\(nutrient.name) (\(nutrient.unit))" : nutrient.name
    }
}
