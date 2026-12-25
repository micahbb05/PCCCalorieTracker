import SwiftUI

/// What correcting a saved food would change in the recipes that use it.
struct CanopyRecipeFix: Identifiable {
    struct Change: Identifiable {
        let old: Recipe
        let new: Recipe
        var id: UUID { old.id }
    }

    let id = UUID()
    let changes: [Change]

    /// Nil when no recipe's calories or nutrients would change.
    init?(from old: QuickAddFood, to new: QuickAddFood, in recipes: [Recipe]) {
        changes = recipes.compactMap { recipe in
            var fixed = recipe
            fixed.ingredients = recipe.ingredients.map { $0.fixed(from: old, to: new) ?? $0 }
            guard fixed.totalCalories != recipe.totalCalories
                || fixed.totalNutrients.filter({ $0.value > 0 }) != recipe.totalNutrients.filter({ $0.value > 0 }) else { return nil }
            if recipe.hasAutomaticServing { fixed.useAutomaticServing() }
            return Change(old: recipe, new: fixed)
        }
        if changes.isEmpty { return nil }
    }
}

extension RecipeIngredient {
    /// This ingredient with the food's correction, in the amount the recipe uses. Nil when it isn't that food.
    func fixed(from old: QuickAddFood, to new: QuickAddFood) -> RecipeIngredient? {
        let hasSameName = CanopySwaps.key(name) == CanopySwaps.key(old.name)
        if let sourceQuickAddID {
            // Renamed and given its own numbers, it has become another food.
            guard sourceQuickAddID == old.id, hasSameName || matches(old) else { return nil }
        } else {
            guard hasSameName, matches(old) else { return nil }
        }

        let size: Double
        let unit: String
        let amount: Double
        if let servingSize = Self.convert(new.servingAmount, from: new.servingUnit, to: servingUnit) {
            (size, unit, amount) = (servingSize, servingUnit, loggedServingAmount)
        } else if let eaten = Self.convert(loggedServingAmount, from: servingUnit, to: old.servingUnit) {
            // The serving is described another way now, such as 40 g for 1 piece, so keep the number of servings.
            (size, unit, amount) = (new.servingAmount, new.servingUnit, eaten / old.servingAmount * new.servingAmount)
        } else {
            return nil
        }
        guard size >= 0.01 else { return nil }
        return RecipeIngredient(
            id: id,
            sourceQuickAddID: old.id,
            name: hasSameName ? new.name : name,
            baseCalories: new.calories,
            baseNutrients: new.nutrientValues,
            baseServingAmount: size,
            servingUnit: unit,
            logMultiplier: amount / size
        )
    }

    /// Whether the numbers are still the saved food's.
    private func matches(_ food: QuickAddFood) -> Bool {
        guard let size = Self.convert(food.servingAmount, from: food.servingUnit, to: servingUnit) else { return false }
        let expected = Double(food.calories) * baseServingAmount / size
        return abs(Double(baseCalories) - expected) <= 1
    }

    /// Nil when one unit can't be turned into the other.
    private static func convert(_ amount: Double, from unit: String, to other: String) -> Double? {
        if CanopyUnit(unit).label(for: 2) == CanopyUnit(other).label(for: 2) { return amount }
        guard let one = normalizedRecipeMeasurement(amount: 1, unit: unit),
              let otherOne = normalizedRecipeMeasurement(amount: 1, unit: other), one.isWeight == otherOne.isWeight else { return nil }
        return amount * one.value / otherOne.value
    }
}

/// Asks whether a corrected food should also change the recipes that use it.
struct CanopyRecipeFixView: View {
    let fix: CanopyRecipeFix
    /// Compared when a recipe's calories stay the same.
    let nutrients: [NutrientDefinition]
    let onUpdate: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var count: String { fix.changes.count == 1 ? "1 recipe" : "\(fix.changes.count) recipes" }

    var body: some View {
        List(fix.changes) { change in
            let values = values(change)
            CanopyStackingRow(alignment: .firstTextBaseline, spacing: 12) {
                Text(change.old.name).font(.body.weight(.medium)).foregroundStyle(Canopy.ink)
                CanopyRowSpacer(minLength: 8)
                HStack(spacing: 6) {
                    Text(values.old.formatted()).foregroundStyle(Canopy.secondary)
                    Image(systemName: "arrow.right").font(.footnote).foregroundStyle(Canopy.secondary)
                    Text("\(Text(values.new.formatted()).fontWeight(.semibold)) \(values.unit)").foregroundStyle(Canopy.ink)
                }
                .monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(change.old.name)
            .accessibilityValue("\(values.old) to \(values.new) \(values.unit)")
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Canopy.line)
            .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("\(count) \(fix.changes.count == 1 ? "uses" : "use") this food")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 2) {
                CanopyMainButton(title: "Update \(count)") {
                    onUpdate()
                    dismiss()
                }
                Button("Only this food") { dismiss() }
                    .font(.body.weight(.medium))
                    .canopyTap(.borderless)
                    .frame(minHeight: 44)
            }
        }
    }

    private func values(_ change: CanopyRecipeFix.Change) -> (old: Int, new: Int, unit: String) {
        let calories = (old: change.old.totalCalories, new: change.new.totalCalories, unit: "cal")
        guard calories.old == calories.new else { return calories }
        let old = change.old.totalNutrients, new = change.new.totalNutrients
        let rest = Set(old.keys).union(new.keys).subtracting(NutrientCatalog.nonTrackableKeys).sorted().map(NutrientCatalog.definition(for:))
        guard let changed = (nutrients + rest).first(where: { old[$0.key, default: 0] != new[$0.key, default: 0] }) else { return calories }
        return (old[changed.key] ?? 0, new[changed.key] ?? 0, "\(changed.unit) \(changed.name.lowercased())")
    }
}
