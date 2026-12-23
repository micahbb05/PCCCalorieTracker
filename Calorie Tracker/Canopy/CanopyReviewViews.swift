import SwiftUI

/// The foods AI found, ready to correct and log.
struct CanopyEstimateView: View {
    let nutrients: [NutrientDefinition]
    let onLog: ([CanopyPortion], MealGroup) -> Void
    let onSaveFood: (CanopyPortion) -> Void

    @State private var portions: [CanopyPortion]
    @State private var meal: MealGroup
    @State private var editing: CanopyPortion?

    init(
        portions: [CanopyPortion],
        meal: MealGroup,
        nutrients: [NutrientDefinition],
        onSaveFood: @escaping (CanopyPortion) -> Void,
        onLog: @escaping ([CanopyPortion], MealGroup) -> Void
    ) {
        self.nutrients = nutrients
        self.onLog = onLog
        self.onSaveFood = onSaveFood
        _portions = State(initialValue: portions)
        _meal = State(initialValue: meal)
    }

    private var calories: Int { portions.reduce(0) { $0 + $1.calories } }

    var body: some View {
        CanopyScreen(title: "Check your food", collapsedSubtitle: "\(calories.formatted()) cal") {
            CanopyFoodHeader(
                calories: calories,
                values: portions.reduce(into: [:]) { totals, portion in totals.merge(portion.nutrients, uniquingKeysWith: +) },
                nutrients: nutrients
            )
        } rows: {
            CanopySectionTitle(title: portions.count == 1 ? "1 food" : "\(portions.count) foods")
            if portions.isEmpty {
                Text("No foods were found. Close this and try another photo or description.")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach($portions) { $portion in
                HStack(spacing: 12) {
                    Button { editing = portion } label: {
                        CanopyRow(
                            title: portion.food.name,
                            subtitle: ["\(portion.calories.formatted()) cal", portion.food.source].compactMap(\.self).joined(separator: ", ")
                        ) {
                            FoodLogIconView(token: FoodIconMLMapper.icon(for: portion.food.name), accent: Canopy.accent, size: 26)
                        }
                    }
                    .canopyTap(.plain)
                    .accessibilityHint("Edits this food")
                    CanopyServingButton(
                        name: portion.food.name,
                        amount: portion.amount,
                        unit: portion.food.servingUnit,
                        caloriesPerUnit: portion.food.calories / portion.food.servingAmount
                    ) { new in withAnimation(.snappy) { portion.amount = new } }
                    .layoutPriority(1)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button("Remove", systemImage: "trash", role: .destructive) { portions.removeAll { $0.id == portion.id } }
                }
            }
            CanopySectionTitle(title: "Meal")
            CanopyMealPicker(meal: $meal).listRowSeparator(.hidden)
            Text("Servings are estimates. Tap one to correct it, or tap a food to change its name and nutrition.")
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
                .listRowSeparator(.hidden)
        }
        .animation(.snappy, value: portions.count)
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: "Log \(calories.formatted()) cal to \(meal.title.lowercased())") { onLog(portions, meal) }
                .disabled(portions.isEmpty)
        }
        .sheet(item: $editing) { portion in
            CanopySheet {
                CanopyFoodEditor(
                    title: "Edit food",
                    portion: portion,
                    meal: nil,
                    action: .update,
                    nutrients: nutrients,
                    onSaveFood: onSaveFood,
                    onDelete: { portions.removeAll { $0.id == portion.id } }
                ) { updated, _ in
                    if let index = portions.firstIndex(where: { $0.id == updated.id }) { portions[index] = updated }
                }
            }
        }
    }
}

/// Logs a workout by time, distance or calories.
struct CanopyExerciseView: View {
    let weightPounds: Int
    let onAdd: (AddExerciseDraft) -> Void

    @State private var type = ExerciseType.weightLifting
    @State private var name = ""
    @State private var minutes = 45.0
    @State private var miles = 3.0
    @State private var burned = 200.0
    @Environment(\.dismiss) private var dismiss

    private var usesDistance: Bool { type == .running || type == .cycling }

    private var calories: Int {
        if type == .directCalories { return Int(burned.rounded()) }
        return ExerciseCalorieService.fullCalories(
            type: type,
            durationMinutes: usesDistance ? 0 : Int(minutes),
            distanceMiles: usesDistance ? miles : nil,
            weightPounds: weightPounds
        )
    }

    var body: some View {
        CanopyScreen(title: "Add exercise", collapsedSubtitle: "\(calories.formatted()) cal") {
            CanopyFoodHeader(calories: calories, caption: "calories burned", values: [:], nutrients: [])
        } rows: {
            CanopySectionTitle(title: "Activity")
            ForEach(ExerciseType.allCases) { option in
                Button {
                    withAnimation(.snappy) { type = option }
                    Haptics.selection()
                } label: {
                    HStack {
                        CanopyRow(option.title, symbol: option.iconName)
                        if option == type {
                            Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Canopy.accent)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == type ? .isSelected : [])
            }
            if type == .directCalories {
                TextField("Name, such as basketball", text: $name).submitLabel(.done)
            }
            CanopySectionTitle(title: usesDistance ? "Distance" : type == .directCalories ? "Calories burned" : "Time")
            Group {
                if usesDistance {
                    CanopyAmountControl(amount: $miles, unit: "mi")
                } else if type == .directCalories {
                    CanopyAmountControl(amount: $burned, unit: "cal")
                } else {
                    CanopyAmountControl(amount: $minutes, unit: "min")
                }
            }
            .id(usesDistance ? "mi" : type == .directCalories ? "cal" : "min")
            .listRowSeparator(.hidden)
        }
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: "Add exercise") {
                let custom = name.trimmingCharacters(in: .whitespacesAndNewlines)
                onAdd(AddExerciseDraft(
                    exerciseType: type,
                    customName: type == .directCalories && !custom.isEmpty ? custom : nil,
                    durationMinutes: usesDistance || type == .directCalories ? 0 : Int(minutes),
                    distanceMiles: usesDistance ? miles : nil,
                    calories: calories
                ))
                dismiss()
            }
            .disabled(calories <= 0)
        }
        .canopyKeyboardDone()
    }
}

/// Chooses how much of the calorie balance to keep working off.
struct CanopyBalanceView: View {
    let balance: Int
    let isBalancingEnabled: Bool
    let onSave: (Int) -> Void

    @State private var kept: Double
    @Environment(\.dismiss) private var dismiss

    init(balance: Int, isBalancingEnabled: Bool, onSave: @escaping (Int) -> Void) {
        self.balance = balance
        self.isBalancingEnabled = isBalancingEnabled
        self.onSave = onSave
        _kept = State(initialValue: Double(abs(balance)))
    }

    private var total: Int { abs(balance) }
    /// Tens, while the end of the slider is still the exact balance.
    private var amount: Int { kept >= Double(total) ? total : min(Int((kept / 10).rounded()) * 10, total) }

    private var explanation: String {
        let daily = CalorieBalanceState.dailyAdjustment(for: balance < 0 ? -amount : amount)
        guard daily != 0 else { return "Your daily goal won't be adjusted." }
        let days = CalorieBalanceState.estimatedDays(for: amount)
        return "\(daily > 0 ? "Subtracts" : "Adds") \(abs(daily)) cal a day to start, for about \(days) \(days == 1 ? "day" : "days")\(isBalancingEnabled ? "" : " once balancing is on")."
    }

    var body: some View {
        CanopyScreen(title: "Adjust balance") {
            CanopyFoodHeader(calories: amount, caption: "calories to balance", values: [:], nutrients: [])
        } rows: {
            CanopySectionTitle(title: "Keep", detail: "Let go of \((total - amount).formatted()) cal")
            Slider(value: $kept, in: 0...Double(max(total, 1)))
                .tint(Canopy.accent)
                .accessibilityLabel("Calories to balance")
                .accessibilityValue("\(amount) of \(total) calories")
                .listRowSeparator(.hidden)
            HStack {
                Button("None") { kept = 0 }
                Button("Half") { kept = Double(total / 2) }
                Button("All") { kept = Double(total) }
            }
            .canopyTap(.bordered)
            .buttonBorderShape(.capsule)
            .listRowSeparator(.hidden)
            Text(explanation)
                .font(.subheadline)
                .foregroundStyle(Canopy.secondary)
                .listRowSeparator(.hidden)
        }
        .animation(.snappy, value: amount)
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: "Save") {
                onSave(amount)
                dismiss()
            }
        }
    }
}
