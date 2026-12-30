import SwiftUI

/// Where one food goes when several requests are checked together.
struct CanopyReviewOrigin: Equatable {
    let meal: MealGroup
    let sentAt: Date
    /// Such as "yesterday". Nil for today.
    var day: String?

    /// Where each food goes, by food id. Empty when they all go to the same place.
    static func labels(_ origins: [String: CanopyReviewOrigin], picked: MealGroup?) -> [String: String] {
        let labels = origins.mapValues { [(picked ?? $0.meal).title, $0.day].compactMap(\.self).joined(separator: " ") }
        return Set(labels.values).count > 1 ? labels : [:]
    }

    /// The meal picked for all of them, or the one they already share.
    static func meal(_ origins: some Collection<CanopyReviewOrigin>, picked: MealGroup?) -> MealGroup? {
        let meals = Set(origins.map(\.meal))
        return picked ?? (meals.count == 1 ? meals.first : nil)
    }
}

/// The foods AI found, ready to correct and log.
struct CanopyEstimateView: View {
    let nutrients: [NutrientDefinition]
    /// When the food was sent, beside the meal it goes to.
    let mealDetail: String?
    /// The foods as AI last returned them. New ones replace what is on screen.
    let estimate: [CanopyPortion]
    let isUpdating: Bool
    let updateError: String?
    /// The update is a Pro estimate instead of a correction.
    let isRedoing: Bool
    /// Set when this iPhone made the numbers.
    let phoneSource: CanopyPhoneSource?
    /// Asks for Pro estimates of these foods.
    let onGetPro: () -> Void
    /// Sends a correction to AI. Nil when there is nothing left to ask again about.
    let onAddDetails: ((String, [CanopyPortion]) -> Void)?
    /// Where each food goes, by food id. Empty when they came from one request.
    let origins: [String: CanopyReviewOrigin]
    /// The meal is nil when each food goes to its own.
    let onLog: ([CanopyPortion], MealGroup?) -> Void
    let onClose: () -> Void
    let onSaveFood: (CanopyPortion) -> Void

    @State private var portions: [CanopyPortion]
    @State private var pickedMeal: MealGroup?
    @State private var editing: CanopyPortion?
    @State private var isAddingDetails = false
    @Environment(\.canopyCard) private var card

    init(
        portions: [CanopyPortion],
        meal: MealGroup?,
        mealDetail: String? = nil,
        origins: [String: CanopyReviewOrigin] = [:],
        nutrients: [NutrientDefinition],
        isUpdating: Bool = false,
        updateError: String? = nil,
        isRedoing: Bool = false,
        phoneSource: CanopyPhoneSource? = nil,
        onGetPro: @escaping () -> Void = {},
        onAddDetails: ((String, [CanopyPortion]) -> Void)? = nil,
        onClose: @escaping () -> Void,
        onSaveFood: @escaping (CanopyPortion) -> Void,
        onLog: @escaping ([CanopyPortion], MealGroup?) -> Void
    ) {
        self.nutrients = nutrients
        self.mealDetail = mealDetail
        self.origins = origins
        estimate = portions
        self.isUpdating = isUpdating
        self.updateError = updateError
        self.isRedoing = isRedoing
        self.phoneSource = phoneSource
        self.onGetPro = onGetPro
        self.onAddDetails = onAddDetails
        self.onClose = onClose
        self.onLog = onLog
        self.onSaveFood = onSaveFood
        _portions = State(initialValue: portions)
        _pickedMeal = State(initialValue: meal)
    }

    private var calories: Int { portions.reduce(0) { $0 + $1.calories } }

    private var listedOrigins: [String: CanopyReviewOrigin] {
        let listed = Set(portions.map(\.id))
        return origins.filter { listed.contains($0.key) }
    }

    private var meal: MealGroup? { CanopyReviewOrigin.meal(listedOrigins.values, picked: pickedMeal) }

    var body: some View {
        let places = CanopyReviewOrigin.labels(listedOrigins, picked: pickedMeal)
        CanopyScreen(title: "Check your food", collapsedSubtitle: "\(calories.formatted()) cal", bottomGap: card == nil ? 40 : 16, fadesBehindButton: true) {
            CanopyFoodHeader(
                calories: calories,
                values: NetCarbs.totals(portions.map(\.nutrients)),
                nutrients: nutrients
            )
        } rows: {
            CanopySectionTitle(title: portions.count == 1 ? "1 food" : "\(portions.count) foods", isFirst: true)
            if portions.isEmpty {
                Text(estimate.isEmpty ? "No foods were found. Close this and try another photo or description." : "You removed every food.")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach($portions) { $portion in
                CanopyStackingRow(spacing: 12) {
                    Button { editing = portion } label: {
                        CanopyRow(
                            title: portion.food.name,
                            subtitle: ["\(portion.calories.formatted()) cal", places[portion.id], portion.food.source].compactMap(\.self).joined(separator: ", ")
                        )
                    }
                    .canopyTap(.plain)
                    .accessibilityHint("Edits this food")
                    CanopyServingButton(
                        name: portion.food.name,
                        amount: portion.amount,
                        unit: portion.food.servingUnit,
                        caloriesPerUnit: portion.food.calories / portion.food.servingAmount,
                        servingSize: portion.food.servingAmount,
                        onChangeUnit: { change in withAnimation(.snappy) { portion.changeUnit(change) } }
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
            if let phoneSource, !isUpdating { CanopyPhoneSourceRow(source: phoneSource, onSubscribe: onGetPro) }
            if isUpdating {
                HStack(spacing: 12) {
                    ProgressView().frame(width: 38, height: 38)
                    Text(isRedoing ? "Getting \(CanopyPro.estimates)…" : "Updating with your details…").foregroundStyle(Canopy.secondary)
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
            CanopyMealRows(
                meal: Binding(get: { meal }, set: { new in withAnimation(.snappy) { pickedMeal = new } }),
                detail: meal == nil ? "Each to its own" : mealDetail
            )
        }
        .animation(.snappy, value: portions.count)
        .animation(.snappy, value: isUpdating)
        .onChange(of: estimate.map(\.id)) { portions = estimate }
        .sheet(isPresented: $isAddingDetails) {
            AIDetailsSheet(title: "Tell AI more") { onAddDetails?($0, portions) }
        }
        .safeAreaBar(edge: .bottom) {
            if isUpdating {
                CanopyMainButton(title: "Updating…") {}
                    .disabled(true)
            } else if estimate.isEmpty {
                CanopyMainButton(title: "Close", action: onClose)
            } else {
                CanopyMainButton(
                    title: portions.isEmpty ? "Done" : "Log \(calories.formatted()) cal" + (meal.map { " to \($0.title.lowercased())" } ?? ""),
                    shortTitle: portions.isEmpty ? "Done" : "Log \(calories.formatted()) cal"
                ) { onLog(portions, meal) }
            }
        }
        .canopyCardPage(item: $editing) { portion in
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
    }

    private func removePortion(_ portion: CanopyPortion) {
        portions.removeAll { $0.id == portion.id }
        Haptics.removal()
    }
}

/// Logs a workout by time, distance or calories, or changes one already logged.
struct CanopyExerciseView: View {
    let weightPounds: Int
    var editing: ExerciseEntry?
    var onDelete: (() -> Void)?
    let onAdd: (AddExerciseDraft) -> Void

    @State private var type: ExerciseType
    @State private var name: String
    @State private var minutes: Double
    @State private var runMiles: Double
    @State private var rideMiles: Double
    @State private var burned: Double
    @State private var isZeroTyped = false
    /// As the screen opened, to tell whether anything has changed.
    private let original: Values
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Values: Equatable {
        var type: ExerciseType
        var name: String
        var amount: Double
    }

    /// Opens on the last kind of workout, since most people repeat a few.
    init(
        weightPounds: Int,
        last: ExerciseEntry? = nil,
        editing: ExerciseEntry? = nil,
        onDelete: (() -> Void)? = nil,
        onAdd: @escaping (AddExerciseDraft) -> Void
    ) {
        self.weightPounds = weightPounds
        self.editing = editing
        self.onDelete = onDelete
        self.onAdd = onAdd
        let last = editing ?? last.flatMap { ExerciseType.allCases.contains($0.exerciseType) ? $0 : nil }
        _type = State(initialValue: last?.exerciseType ?? .weightLifting)
        _name = State(initialValue: last?.customName ?? "")
        let lastMiles = last?.distanceMiles.flatMap { $0 > 0 ? $0 : nil }
        // A new run starts at an even mile, not at the odd distance of the last one.
        let runMiles = editing == nil ? 1 : lastMiles ?? 1
        let rideMiles = editing != nil || last?.exerciseType == .cycling ? lastMiles ?? 3 : 3
        _runMiles = State(initialValue: runMiles)
        _rideMiles = State(initialValue: rideMiles)
        let isTimed = (last?.exerciseType == .weightLifting || last?.exerciseType == .swimming) && (last?.durationMinutes ?? 0) > 0
        _minutes = State(initialValue: isTimed ? Double(last?.durationMinutes ?? 45) : 45)
        let isCustom = last?.exerciseType == .directCalories && (last?.calories ?? 0) > 0
        _burned = State(initialValue: isCustom ? Double(last?.calories ?? 200) : 200)
        let type = last?.exerciseType ?? .weightLifting
        original = Values(
            type: type,
            name: last?.customName ?? "",
            amount: Self.amount(type, minutes: _minutes.wrappedValue, miles: type == .running ? runMiles : rideMiles, burned: _burned.wrappedValue)
        )
    }

    private static func amount(_ type: ExerciseType, minutes: Double, miles: Double, burned: Double) -> Double {
        switch type {
        case .running, .cycling: miles
        case .directCalories: burned
        case .weightLifting, .swimming: minutes
        }
    }

    private var current: Values {
        Values(type: type, name: name, amount: Self.amount(type, minutes: minutes, miles: miles, burned: burned))
    }

    /// Swimming can't be added anymore, but one logged before keeps its type.
    private var types: [ExerciseType] {
        guard let old = editing?.exerciseType, !ExerciseType.allCases.contains(old) else { return ExerciseType.allCases }
        return ExerciseType.allCases + [old]
    }

    private var miles: Double { type == .running ? runMiles : rideMiles }
    private var usesDistance: Bool { type == .running || type == .cycling }

    private var calories: Int {
        // What was logged stays until something is changed, even if weight has since.
        if let editing, current.type == original.type, current.amount == original.amount { return editing.calories }
        if type == .directCalories { return Int(burned.rounded()) }
        return ExerciseCalorieService.fullCalories(
            type: type,
            durationMinutes: usesDistance ? 0 : Int(minutes),
            distanceMiles: usesDistance ? miles : nil,
            weightPounds: weightPounds
        )
    }

    var body: some View {
        CanopyScreen(title: editing == nil ? "Add exercise" : "Edit exercise", collapsedSubtitle: "\(calories.formatted()) cal", fadesBehindButton: true) {
            CanopyFoodHeader(calories: calories, caption: "calories burned", values: [:], nutrients: [])
        } rows: {
            Group {
                if typeSize.isAccessibilitySize {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                        ForEach(types) { tile($0) }
                    }
                } else {
                    HStack(spacing: 8) {
                        ForEach(types) { tile($0) }
                    }
                }
            }
            .canopyFirstRow()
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
                    CanopyAmountControl(amount: type == .running ? $runMiles : $rideMiles, unit: "mi", common: [1, 2, 3, 5], isZeroTyped: $isZeroTyped)
                } else if type == .directCalories {
                    CanopyAmountControl(amount: $burned, unit: "cal", common: [100, 200, 300, 500], isZeroTyped: $isZeroTyped)
                } else {
                    CanopyAmountControl(amount: $minutes, unit: "min", common: [20, 30, 45, 60], isZeroTyped: $isZeroTyped)
                }
            }
            .id(usesDistance ? type.rawValue : type == .directCalories ? "cal" : "min")
            .listRowSeparator(.hidden)
            if let onDelete {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    onDelete()
                    dismiss()
                }
                .buttonStyle(.borderless)
                .tint(.red)
                .foregroundStyle(.red)
                .padding(.top, 8)
            }
        }
        .canopyUnsavedChanges(editing != nil && current != original)
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: editing != nil ? "Save" : calories > 0 ? "Add \(calories.formatted()) cal burned" : "Add exercise") {
                if editing != nil, current == original { return dismiss() }
                let custom = name.trimmingCharacters(in: .whitespacesAndNewlines)
                onAdd(AddExerciseDraft(
                    exerciseType: type,
                    customName: type != .directCalories ? (editing?.exerciseType == type ? editing?.customName : nil) : custom.isEmpty ? nil : custom,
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
