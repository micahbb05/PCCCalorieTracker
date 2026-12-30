import SwiftUI

/// The page for choosing which nutrients to track, opened from Goals and Settings.
struct CanopyNutrientPicker: View {
    let nutrients: [NutrientDefinition]
    @Binding var trackedKeys: [String]

    var body: some View {
        CanopyScreen(title: "Nutrients", showsHeader: false) {
            EmptyView()
        } rows: {
            Group {
                if trackedKeys.count > 1 { order }
                CanopyNutrientChoices(nutrients: nutrients, trackedKeys: $trackedKeys)
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
        }
        .animation(.snappy, value: trackedKeys)
    }

    /// The tracked ones in the order they show everywhere, to drag into another.
    @ViewBuilder
    private var order: some View {
        CanopySectionTitle(title: "Order")
        ForEach(trackedKeys, id: \.self) { key in
            HStack(spacing: 12) {
                Text(CanopyNutrientChoices.title(NutrientCatalog.definition(for: key), among: nutrients))
                    .font(.body.weight(.medium))
                    .foregroundStyle(Canopy.ink)
                Spacer(minLength: 8)
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
            .accessibilityActions {
                if key != trackedKeys.first { Button("Move up") { move(key, by: -1) } }
                if key != trackedKeys.last { Button("Move down") { move(key, by: 1) } }
            }
            .listRowSeparator(.hidden, edges: key == trackedKeys.last ? .all : .top)
        }
        .onMove { trackedKeys.move(fromOffsets: $0, toOffset: $1) }
    }

    private func move(_ key: String, by step: Int) {
        guard let index = trackedKeys.firstIndex(of: key), trackedKeys.indices.contains(index + step) else { return }
        trackedKeys.swapAt(index, index + step)
    }
}

/// Rows to check off, grouped so the list is quick to scan. Setup shows the same ones.
struct CanopyNutrientChoices: View {
    let nutrients: [NutrientDefinition]
    @Binding var trackedKeys: [String]

    var isSetup = false
    /// Setup shows each tracked nutrient's goal, to tap and change.
    var goal: ((NutrientDefinition) -> Int)?
    var onEditGoal: (NutrientDefinition) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Group: String, CaseIterable {
        case macros = "Macros"
        case details = "Fiber, sugar and fats"
        case minerals = "Vitamins and minerals"

        init(_ key: String) {
            switch key {
            case "g_protein", "g_carbs", NetCarbs.key, "g_fat": self = .macros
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
                ForEach(members) { nutrient in
                    if isSetup { setupRow(nutrient) } else { row(nutrient, isLast: nutrient.key == members.last?.key) }
                }
            }
        }
    }

    /// The goal is its own button, beside the one that checks the nutrient. Below it with large text.
    @ViewBuilder
    private func setupRow(_ nutrient: NutrientDefinition) -> some View {
        let shown = trackedKeys.contains(nutrient.key) ? goal?(nutrient) : nil
        row(nutrient, isLast: true)
            .overlay(alignment: .trailing) {
                if let shown, !typeSize.isAccessibilitySize { goalButton(nutrient, shown).padding(.trailing, 32) }
            }
        if let shown, typeSize.isAccessibilitySize { goalButton(nutrient, shown).padding(.leading, 12) }
    }

    private func goalButton(_ nutrient: NutrientDefinition, _ goal: Int) -> some View {
        Button {
            Haptics.impact(.light)
            onEditGoal(nutrient)
        } label: {
            Text("\(goal.formatted()) \(nutrient.unit)")
                .font(.body.weight(.semibold)).monospacedDigit()
                .foregroundStyle(Canopy.arc)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .glassEffect(.regular.interactive(), in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(nutrient.name) goal")
        .accessibilityValue("\(goal.formatted()) \(nutrient.unit) a day")
        .accessibilityHint("Changes the goal")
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
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.title(nutrient, among: nutrients))
                        .font(.body.weight(.medium))
                        .foregroundStyle(Canopy.ink)
                    if nutrient.key == NetCarbs.key {
                        Text("Carbs minus fiber").font(.subheadline).foregroundStyle(Canopy.secondary)
                    }
                }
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
    static func title(_ nutrient: NutrientDefinition, among nutrients: [NutrientDefinition]) -> String {
        let isRepeated = nutrients.contains { $0.key != nutrient.key && $0.name == nutrient.name }
        return isRepeated ? "\(nutrient.name) (\(nutrient.unit))" : nutrient.name
    }
}
