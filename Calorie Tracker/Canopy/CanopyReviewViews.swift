import SwiftUI

/// The foods AI found, ready to correct and log.
struct CanopyEstimateView: View {
    let nutrients: [NutrientDefinition]
    /// The foods as AI last returned them. New ones replace what is on screen.
    let estimate: [CanopyPortion]
    let isUpdating: Bool
    let updateError: String?
    /// Sends a correction to AI. Nil when there is nothing left to ask again about.
    let onAddDetails: ((String, [CanopyPortion]) -> Void)?
    let onLog: ([CanopyPortion], MealGroup) -> Void
    let onSaveFood: (CanopyPortion) -> Void

    @State private var portions: [CanopyPortion]
    @State private var meal: MealGroup
    @State private var editing: CanopyPortion?
    @State private var isAddingDetails = false
    /// Without these foods.
    @Environment(\.canopyCaloriesLeft) private var caloriesLeft

    init(
        portions: [CanopyPortion],
        meal: MealGroup,
        nutrients: [NutrientDefinition],
        isUpdating: Bool = false,
        updateError: String? = nil,
        onAddDetails: ((String, [CanopyPortion]) -> Void)? = nil,
        onSaveFood: @escaping (CanopyPortion) -> Void,
        onLog: @escaping ([CanopyPortion], MealGroup) -> Void
    ) {
        self.nutrients = nutrients
        estimate = portions
        self.isUpdating = isUpdating
        self.updateError = updateError
        self.onAddDetails = onAddDetails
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
                CanopyStackingRow(spacing: 12) {
                    Button { editing = portion } label: {
                        CanopyRow(
                            title: portion.food.name,
                            subtitle: ["\(portion.calories.formatted()) cal", portion.food.source].compactMap(\.self).joined(separator: ", ")
                        )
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
                    Button("Remove", systemImage: "trash", role: .destructive) { removePortion(portion) }
                        .tint(.red)
                }
            }
            // The update replaces these foods, so changes made now would be lost.
            .disabled(isUpdating)
            if isUpdating {
                HStack(spacing: 12) {
                    ProgressView().frame(width: 38, height: 38)
                    Text("Updating with your details…").foregroundStyle(Canopy.secondary)
                }
                .accessibilityElement(children: .combine)
            } else if onAddDetails != nil {
                Button { isAddingDetails = true } label: {
                    CanopyRow("Tell AI more", symbol: "sparkles", showsChevron: true)
                }
                .canopyTap(.plain)
                if let updateError {
                    Text("Couldn't update your food. \(updateError)")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .listRowSeparator(.hidden)
                }
            }
            CanopySectionTitle(title: "Meal")
            CanopyMealPicker(meal: $meal).listRowSeparator(.hidden)
        }
        .environment(\.canopyCaloriesLeft, caloriesLeft.map { $0 - calories })
        .animation(.snappy, value: portions.count)
        .animation(.snappy, value: isUpdating)
        .onChange(of: estimate.map(\.id)) { portions = estimate }
        .sheet(isPresented: $isAddingDetails) {
            AIDetailsSheet(title: "Tell AI more") { onAddDetails?($0, portions) }
        }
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
                    onDelete: { removePortion(portion) }
                ) { updated, _ in
                    if let index = portions.firstIndex(where: { $0.id == updated.id }) { portions[index] = updated }
                }
            }
            // The editor takes this food off itself.
            .environment(\.canopyCaloriesLeft, caloriesLeft.map { $0 - calories + portion.calories })
        }
    }

    private func removePortion(_ portion: CanopyPortion) {
        portions.removeAll { $0.id == portion.id }
        Haptics.removal()
    }
}

/// Logs a workout by time, distance or calories.
struct CanopyExerciseView: View {
    let weightPounds: Int
    let onAdd: (AddExerciseDraft) -> Void

    @State private var type: ExerciseType
    @State private var name: String
    @State private var minutes: Double
    @State private var miles: Double
    @State private var burned: Double
    @State private var isZeroTyped = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Opens on the last workout, since most people repeat a few.
    init(weightPounds: Int, last: ExerciseEntry?, onAdd: @escaping (AddExerciseDraft) -> Void) {
        self.weightPounds = weightPounds
        self.onAdd = onAdd
        let last = last.flatMap { ExerciseType.allCases.contains($0.exerciseType) ? $0 : nil }
        _type = State(initialValue: last?.exerciseType ?? .weightLifting)
        _name = State(initialValue: last?.customName ?? "")
        _miles = State(initialValue: last?.distanceMiles.flatMap { $0 > 0 ? $0 : nil } ?? 3)
        let isTimed = last?.exerciseType == .weightLifting && (last?.durationMinutes ?? 0) > 0
        _minutes = State(initialValue: isTimed ? Double(last?.durationMinutes ?? 45) : 45)
        let isCustom = last?.exerciseType == .directCalories && (last?.calories ?? 0) > 0
        _burned = State(initialValue: isCustom ? Double(last?.calories ?? 200) : 200)
    }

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
            Group {
                if typeSize.isAccessibilitySize {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                        ForEach(ExerciseType.allCases) { tile($0) }
                    }
                } else {
                    HStack(spacing: 8) {
                        ForEach(ExerciseType.allCases) { tile($0) }
                    }
                }
            }
            .padding(.top, 8)
            .listRowSeparator(.hidden)
            if type == .directCalories {
                TextField("Name, such as basketball", text: $name)
                    .submitLabel(.done)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(Canopy.fill, in: .rect(cornerRadius: 14))
                    .listRowSeparator(.hidden)
            }
            CanopySectionTitle(title: usesDistance ? "Distance" : type == .directCalories ? "Calories burned" : "Time")
            Group {
                if usesDistance {
                    CanopyAmountControl(amount: $miles, unit: "mi", common: [1, 2, 3, 5], isZeroTyped: $isZeroTyped)
                } else if type == .directCalories {
                    CanopyAmountControl(amount: $burned, unit: "cal", common: [100, 200, 300, 500], isZeroTyped: $isZeroTyped)
                } else {
                    CanopyAmountControl(amount: $minutes, unit: "min", common: [20, 30, 45, 60], isZeroTyped: $isZeroTyped)
                }
            }
            .id(usesDistance ? "mi" : type == .directCalories ? "cal" : "min")
            .listRowSeparator(.hidden)
        }
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: calories > 0 ? "Add \(calories.formatted()) cal burned" : "Add exercise") {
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
            .disabled(calories <= 0 || isZeroTyped)
        }
    }

    private func tile(_ option: ExerciseType) -> some View {
        let isOn = option == type
        return Button {
            withAnimation(.snappy) { type = option }
            Haptics.selection()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: option.iconName).font(.title3).frame(height: typeSize.isAccessibilitySize ? 52 : 24)
                Text(option == .weightLifting ? "Weights" : option.title)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(isOn ? Color.white : Canopy.ink)
            .padding(.horizontal, 4)
            .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(isOn ? Canopy.button : Canopy.fill, in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
