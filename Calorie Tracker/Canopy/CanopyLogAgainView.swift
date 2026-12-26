import SwiftUI

/// Logs food from any day to today, in the same amount or another.
struct CanopyLogAgainView: View {
    let onLog: (CanopyPortion, MealGroup) -> Void

    @State private var portion: CanopyPortion
    @State private var meal: MealGroup
    @State private var isZeroTyped = false
    @State private var height: CGFloat = 330
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    init(entry: MealEntry, meal: MealGroup, onLog: @escaping (CanopyPortion, MealGroup) -> Void) {
        self.onLog = onLog
        _portion = State(initialValue: CanopyPortion(CanopyFood(entry)))
        _meal = State(initialValue: meal)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text(portion.food.name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Canopy.ink)
                    .multilineTextAlignment(.center)
                    .canopyLineLimit(2)
                CanopyAmountControl(amount: $portion.amount, unit: portion.food.servingUnit, isZeroTyped: $isZeroTyped)
                CanopyUsualTextOnly { CanopyMealPicker(meal: $meal) }
                CanopyLargeTextOnly { CanopyMealLine(meal: $meal) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("Log again")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(
                title: "Log \(portion.calories.formatted()) cal to today's \(meal.title.lowercased())",
                shortTitle: "Log \(portion.calories.formatted()) cal"
            ) {
                onLog(portion, meal)
                dismiss()
            }
            .disabled(isZeroTyped)
        }
        // The title and the button take the rest.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height + 140), .large])
        .presentationDragIndicator(.visible)
        .canopyShortSheet()
    }
}
