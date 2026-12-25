import SwiftUI

/// What one meal gave, out of the day's goals.
struct CanopyMealNutrients {
    struct Amount: Identifiable {
        let nutrient: NutrientDefinition
        let total: Int
        let goal: Int
        var id: String { nutrient.key }
    }

    let meal: MealGroup
    let calories: Int
    let amounts: [Amount]
}

/// A meal's heading on a day's page, which opens what the meal gave.
struct CanopyMealHeading: View {
    let meal: CanopyMealNutrients
    /// Right under the page's header.
    var isFirst = false

    @State private var isOpen = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At accessibility text sizes the button to log food comes first.
    private var startsPage: Bool { isFirst && !typeSize.isAccessibilitySize }

    private var heading: CanopyFoodHeading {
        CanopyFoodHeading(
            title: meal.meal.title,
            symbol: Canopy.symbol(for: meal.meal),
            meal: meal.meal,
            detail: "\(meal.calories.formatted()) cal",
            showsChevron: !meal.amounts.isEmpty,
            isFirst: startsPage
        )
    }

    var body: some View {
        // With no nutrients tracked, there is nothing more to see.
        if meal.amounts.isEmpty {
            heading
        } else {
            Button { isOpen = true } label: { heading.contentShape(.rect) }
                .canopyTap(.plain)
                .accessibilityHint("Shows its nutrients")
                .listRowInsets(CanopyFoodHeading.insets(isFirst: startsPage))
                .listRowSeparator(.hidden)
                .sheet(isPresented: $isOpen) { CanopyMealSheet(meal: meal) }
        }
    }
}

private struct CanopyMealSheet: View {
    let meal: CanopyMealNutrients

    @State private var height: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Longer lists scroll, and can be pulled up to the full screen.
    private static let tallest: CGFloat = 560

    init(meal: CanopyMealNutrients) {
        self.meal = meal
        _height = State(initialValue: 110 + CGFloat(meal.amounts.count) * 52)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(meal.meal.title)
                        .font(.headline)
                        .foregroundStyle(Canopy.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(Text(meal.calories.formatted()).foregroundStyle(Canopy.ink).fontWeight(.semibold)) calories")
                        .monospacedDigit()
                        .foregroundStyle(Canopy.secondary)
                }
                .padding(.bottom, 12)
                ForEach(meal.amounts) { row($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
    }

    private var detents: Set<PresentationDetent> {
        if typeSize.isAccessibilitySize { return [.large] }
        return height > Self.tallest ? [.height(Self.tallest), .large] : [.height(height)]
    }

    private func row(_ amount: CanopyMealNutrients.Amount) -> some View {
        let isOver = amount.nutrient.isOver(amount.total, goal: amount.goal)
        let total = Text(amount.total.formatted())
            .foregroundStyle(isOver ? Canopy.overText : Canopy.ink)
            .fontWeight(.semibold)
        return VStack(alignment: .leading, spacing: 7) {
            CanopyStackingRow(alignment: .firstTextBaseline, spacing: 12) {
                Text(amount.nutrient.name)
                    .fontWeight(.medium)
                    .foregroundStyle(Canopy.ink)
                CanopyRowSpacer(minLength: 0)
                Text("\(total) of \(amount.goal.formatted()) \(amount.nutrient.unit)")
                    .monospacedDigit()
                    .foregroundStyle(Canopy.secondary)
            }
            CanopyBar(
                progress: Double(amount.total) / Double(max(amount.goal, 1)),
                color: Canopy.nutrient(amount.nutrient.key), track: Canopy.fill, showsOver: isOver, surface: .clear
            )
            .accessibilityHidden(true)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}
