import SwiftUI

/// Everything about one food on one screen: its amount, meal and nutrition.
struct CanopyFoodEditor: View {
    enum Action {
        case saveEntry, log, saveFood, update

        func title(calories: Int, meal: MealGroup?) -> String {
            switch self {
            case .saveEntry, .update: "Save"
            case .saveFood: "Save food"
            case .log: "Log \(calories.formatted()) cal" + (meal.map { " to \($0.title.lowercased())" } ?? "")
            }
        }
    }

    let title: String
    let action: Action
    let nutrients: [NutrientDefinition]
    /// False when the amount only describes the numbers typed below it, as for a new food.
    let amountScales: Bool
    /// Runs the action. The meal is nil when the screen doesn't ask for one.
    let onDone: (CanopyPortion, MealGroup?) -> Void
    var onSaveFood: ((CanopyPortion) -> Void)?
    var onDelete: (() -> Void)?

    @State private var portion: CanopyPortion
    @State private var meal: MealGroup?
    @State private var hasSaved = false
    @FocusState private var isNaming: Bool
    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        portion: CanopyPortion,
        meal: MealGroup?,
        action: Action,
        nutrients: [NutrientDefinition],
        amountScales: Bool = true,
        onSaveFood: ((CanopyPortion) -> Void)? = nil,
        onDelete: (() -> Void)? = nil,
        onDone: @escaping (CanopyPortion, MealGroup?) -> Void
    ) {
        self.title = title
        self.action = action
        self.nutrients = nutrients
        self.amountScales = amountScales
        self.onSaveFood = onSaveFood
        self.onDelete = onDelete
        self.onDone = onDone
        _portion = State(initialValue: portion)
        _meal = State(initialValue: meal)
    }

    private var hasNutrition: Bool { portion.calories > 0 || portion.nutrients.values.contains { $0 > 0 } }

    var body: some View {
        CanopyScreen(title: title, collapsedSubtitle: "\(portion.calories.formatted()) cal") {
            CanopyFoodHeader(calories: portion.calories, values: portion.nutrients, nutrients: nutrients)
        } rows: {
            HStack(spacing: 12) {
                FoodLogIconView(token: FoodIconMLMapper.icon(for: portion.food.name), accent: Canopy.accent, size: 26)
                    .frame(width: 38, height: 38)
                    .background(Canopy.fill, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Food name", text: $portion.food.name)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Canopy.ink)
                        .focused($isNaming)
                        .submitLabel(.done)
                    if let source = portion.food.source, !source.isEmpty {
                        Text(source).font(.subheadline).foregroundStyle(Canopy.secondary)
                    }
                }
            }

            CanopySectionTitle(title: action == .saveFood ? "Serving" : "How much")
            CanopyAmountControl(amount: amount, unit: portion.food.servingUnit, recent: portion.food.recentAmounts)
                .listRowSeparator(.hidden)
            LabeledContent("Unit") {
                HStack(spacing: 4) {
                    TextField("serving", text: $portion.food.servingUnit)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                    Menu("Units", systemImage: "chevron.up.chevron.down") {
                        ForEach(["oz", "g", "serving", "piece", "cup", "tbsp", "tsp", "ml"], id: \.self) { unit in
                            Button(unit) { portion.food.servingUnit = unit }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .font(.footnote)
                }
            }

            if meal != nil {
                CanopySectionTitle(title: "Meal")
                CanopyMealPicker(meal: Binding(get: { meal ?? .snack }, set: { meal = $0 }))
                    .listRowSeparator(.hidden)
            }

            CanopySectionTitle(title: "Nutrition", detail: "for \(CanopyUnit(portion.food.servingUnit).text(portion.amount))")
            CanopyNumberRow(title: "Calories", unit: "cal", value: value($portion.food.calories))
            ForEach(nutrients) { nutrient in
                CanopyNumberRow(title: nutrient.name, unit: nutrient.unit, value: value(Binding(
                    get: { portion.food.nutrients[nutrient.key] ?? 0 },
                    set: { portion.food.nutrients[nutrient.key] = $0 }
                )))
            }

            if let onSaveFood {
                Button {
                    onSaveFood(portion)
                    hasSaved = true
                    Haptics.notification(.success)
                } label: {
                    Label(hasSaved ? "Saved to your foods" : "Save to my foods", systemImage: hasSaved ? "checkmark" : "bookmark")
                }
                .buttonStyle(.borderless)
                .disabled(hasSaved || !hasNutrition)
                .padding(.top, 8)
            }
            if let onDelete {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    onDelete()
                    dismiss()
                }
                .canopyTap(.borderless)
                .foregroundStyle(.red)
            }
        }
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: action.title(calories: portion.calories, meal: meal)) {
                onDone(portion, meal)
                dismiss()
            }
            .disabled(!hasNutrition)
        }
        .onAppear { if portion.food.name.isEmpty { isNaming = true } }
        .canopyKeyboardDone()
    }

    private var amount: Binding<Double> {
        Binding(
            get: { portion.amount },
            set: { new in
                portion.amount = new
                if !amountScales { portion.food.servingAmount = new }
            }
        )
    }

    /// Shows a stored value at the chosen amount, and stores what is typed the same way.
    private func value(_ stored: Binding<Double>) -> Binding<Int> {
        Binding(
            get: { Int((stored.wrappedValue * portion.scale).rounded()) },
            set: { stored.wrappedValue = Double($0) / max(portion.scale, 0.0001) }
        )
    }
}

// MARK: - Pieces shared by the food screens

/// Calories and the first three nutrients on navy.
struct CanopyFoodHeader: View {
    let calories: Int
    var caption = "calories"
    let values: [String: Int]
    let nutrients: [NutrientDefinition]

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 0) {
                Text(calories.formatted())
                    .font(.system(size: 52, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: Double(calories)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(caption).foregroundStyle(Canopy.headSecondary)
            }
            if !nutrients.isEmpty {
                HStack(spacing: 12) {
                    ForEach(nutrients.prefix(3)) { nutrient in
                        VStack(spacing: 4) {
                            HStack(spacing: 6) {
                                Circle().fill(Canopy.nutrient(nutrient.key)).frame(width: 7, height: 7)
                                Text("\(values[nutrient.key] ?? 0) \(nutrient.unit)")
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .contentTransition(.numericText())
                            }
                            Text(nutrient.name).font(.footnote).foregroundStyle(Canopy.headSecondary)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .animation(.snappy, value: calories)
    }
}

struct CanopyMealPicker: View {
    @Binding var meal: MealGroup

    var body: some View {
        Picker("Meal", selection: $meal) {
            ForEach(MealGroup.logDisplayOrder) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .sensoryFeedback(.selection, trigger: meal)
        .labelsHidden()
    }
}

/// A whole number typed at the end of a row.
struct CanopyNumberRow: View {
    let title: String
    let unit: String
    @Binding var value: Int
    @FocusState private var isTyping: Bool

    var body: some View {
        LabeledContent(title) {
            CanopyNumberField(title: title, unit: unit, value: $value, isTyping: $isTyping)
        }
        .contentShape(.rect)
        .onTapGesture { isTyping = true }
    }
}

/// A whole number typed in place, followed by its unit.
struct CanopyNumberField: View {
    let title: String
    let unit: String
    @Binding var value: Int
    var isTyping: FocusState<Bool>.Binding
    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            TextField("0", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .foregroundStyle(Canopy.ink)
                .focused(isTyping)
                .accessibilityLabel(title)
            Text(unit)
                .foregroundStyle(Canopy.secondary)
                .frame(minWidth: 26, alignment: .leading)
        }
        .onAppear { text = value == 0 ? "" : "\(value)" }
        .onChange(of: value) { _, new in
            if !isTyping.wrappedValue { text = new == 0 ? "" : "\(new)" }
        }
        .onChange(of: text) { _, new in
            if isTyping.wrappedValue { value = min(Int(new.filter(\.isNumber)) ?? 0, 99_999) }
        }
        .onChange(of: isTyping.wrappedValue) { _, typing in
            if !typing { text = value == 0 ? "" : "\(value)" }
        }
    }
}

/// The one main action, floating at the bottom.
struct CanopyMainButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.numericText())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .canopyTap(.glassProminent)
        .tint(Canopy.button)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

/// Wraps a screen shown on its own, with a close button.
struct CanopySheet<Content: View>: View {
    var closesWithDone = false
    var onClose: (() -> Void)?
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content.toolbar {
                ToolbarItem(placement: closesWithDone ? .confirmationAction : .cancellationAction) {
                    Button(closesWithDone ? "Done" : "Cancel", systemImage: closesWithDone ? "checkmark" : "xmark") {
                        Haptics.impact(.light)
                        if let onClose { onClose() } else { dismiss() }
                    }
                }
            }
        }
        .tint(Canopy.accent)
    }
}

extension View {
    /// Number pads have no return key, so give the keyboard a way out.
    func canopyKeyboardDone() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }
}
