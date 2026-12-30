import SwiftUI

/// One food on one screen. Calories and the tracked nutrients come first and are typed right in the header;
/// the meal and serving follow.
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

    private enum Field: Hashable {
        case name, calories, nutrient(String)
    }

    let title: String
    let action: Action
    /// When a food read by AI was sent, beside the meal it goes to.
    let mealDetail: String?
    /// The nutrients being tracked, the only ones asked for.
    let nutrients: [NutrientDefinition]
    /// False when the amount only describes the numbers typed below it, as for a new food.
    let amountScales: Bool
    /// False when logging one of your own foods, which keeps the unit it was saved in.
    let changesUnit: Bool
    /// Runs the action. The meal is nil when the screen doesn't ask for one.
    let onDone: (CanopyPortion, MealGroup?) -> Void
    var onSaveFood: ((CanopyPortion) -> Void)?
    var onDelete: (() -> Void)?
    /// Sends a correction to AI, for a food it read from a photo.
    var onAddDetails: ((String, CanopyPortion) -> Void)?
    /// Set when this iPhone made the numbers.
    var phoneSource: CanopyPhoneSource?

    /// A name that only says how the food was added, such as "Nutrition Facts Scan". It shows behind the empty name field,
    /// and stays the name if nothing is typed over it.
    private let stockName: String?

    @State private var portion: CanopyPortion
    @State private var meal: MealGroup?
    /// As the screen opened, to tell whether anything has changed.
    @State private var originalPortion: CanopyPortion
    @State private var originalMeal: MealGroup?
    @State private var hasSaved = false
    @State private var showsServing = false
    @State private var isZeroTyped = false
    @State private var isAddingDetails = false
    @FocusState private var focus: Field?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        portion: CanopyPortion,
        meal: MealGroup?,
        mealDetail: String? = nil,
        action: Action,
        nutrients: [NutrientDefinition],
        amountScales: Bool = true,
        changesUnit: Bool = true,
        onSaveFood: ((CanopyPortion) -> Void)? = nil,
        onDelete: (() -> Void)? = nil,
        onAddDetails: ((String, CanopyPortion) -> Void)? = nil,
        phoneSource: CanopyPhoneSource? = nil,
        onDone: @escaping (CanopyPortion, MealGroup?) -> Void
    ) {
        self.title = title
        self.action = action
        self.mealDetail = mealDetail
        self.nutrients = nutrients
        self.amountScales = amountScales
        self.changesUnit = changesUnit
        self.onSaveFood = onSaveFood
        self.onDelete = onDelete
        self.onAddDetails = onAddDetails
        self.phoneSource = phoneSource
        self.onDone = onDone
        var portion = portion
        stockName = CanopyFoodSuggestions.isStockName(portion.food.name) ? portion.food.name : nil
        if stockName != nil { portion.food.name = "" }
        _portion = State(initialValue: portion)
        _meal = State(initialValue: meal)
        _originalPortion = State(initialValue: portion)
        _originalMeal = State(initialValue: meal)
    }

    /// The food as it leaves this screen.
    private var namedPortion: CanopyPortion {
        var named = portion
        if let stockName, named.food.name.trimmingCharacters(in: .whitespaces).isEmpty { named.food.name = stockName }
        return named
    }

    /// Carbs and fiber, when net carbs is tracked without them. They are what it is worked out from.
    private var addedParts: [NutrientDefinition] {
        NetCarbs.typed(for: nutrients).filter { !nutrients.contains($0) }
    }

    private var hasNutrition: Bool { portion.calories > 0 || portion.nutrients.values.contains { $0 > 0 } }

    private var hasChanges: Bool {
        let old = originalPortion
        // Amount controls work in hundredths, and can hand the same amount back rounded.
        if abs(portion.amount - old.amount) > 0.005 { return true }
        if abs(portion.food.servingAmount - old.food.servingAmount) > 0.005 { return true }
        if portion.food.name != old.food.name || portion.food.servingUnit != old.food.servingUnit { return true }
        if portion.calories != old.calories || meal != originalMeal { return true }
        // A nutrient cleared to zero is the same as one never filled in.
        let keys = Set(portion.nutrients.keys).union(old.nutrients.keys)
        return keys.contains { portion.nutrients[$0, default: 0] != old.nutrients[$0, default: 0] }
    }

    /// The number after the one being typed, in the order they are shown.
    private var nextField: Field? {
        let order = [.calories] + (nutrients.filter { $0.key != NetCarbs.key } + addedParts).map { Field.nutrient($0.key) }
        guard let focus, let index = order.firstIndex(of: focus), index + 1 < order.count else { return nil }
        return order[index + 1]
    }

    private var servingUnit: String {
        let unit = portion.food.servingUnit.trimmingCharacters(in: .whitespaces)
        return unit.isEmpty ? "serving" : unit
    }

    var body: some View {
        CanopyScreen(title: title, collapsedSubtitle: "\(portion.calories.formatted()) cal", fadesBehindButton: true) {
            nutritionHeader
        } rows: {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Food name", text: $portion.food.name, prompt: stockName.map { Text($0) }, axis: .vertical)
                    .lineLimit(1...3)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Canopy.ink)
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
                    // A field that wraps takes Return as a new line, so treat it as Done.
                    .onChange(of: portion.food.name) { old, new in
                        guard new.contains(where: \.isNewline) else { return }
                        let isReturn = new.count == old.count + 1
                        portion.food.name = isReturn
                            ? new.filter { !$0.isNewline }
                            : new.split(whereSeparator: \.isNewline).joined(separator: " ")
                        if isReturn { focus = nil }
                    }
                if let source = portion.food.source, !source.isEmpty {
                    Text(source).font(.subheadline).foregroundStyle(Canopy.secondary)
                }
            }
            // The whole row starts typing, not only the words.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .contentShape(.rect)
            .onTapGesture { focus = .name }
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))

            if amountScales {
                CanopyStackingRow(spacing: 12) {
                    Text("Serving")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Canopy.ink)
                        .accessibilityHidden(true)
                    CanopyRowSpacer(minLength: 0)
                    CanopyServingButton(
                        name: namedPortion.food.name,
                        amount: portion.amount,
                        unit: servingUnit,
                        caloriesPerUnit: portion.food.calories / portion.food.servingAmount,
                        servingSize: portion.food.servingAmount,
                        servingCount: portion.food.servingCount,
                        units: portion.food.units,
                        onChangeUnit: changesUnit ? { change in withAnimation(.snappy) { portion.changeUnit(change) } } : nil
                    ) { new in
                        withAnimation(.snappy) { portion.amount = new }
                    }
                }
                // The button is already 44 points tall.
                .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
            }

            let others = nutrients.dropFirst(3) + addedParts
            if !others.isEmpty {
                CanopySectionTitle(title: "Other nutrients")
                ForEach(others) { nutrient in
                    if nutrient.key == NetCarbs.key {
                        LabeledContent(nutrient.name) {
                            HStack(spacing: 6) {
                                Text(netCarbs.formatted()).monospacedDigit().foregroundStyle(Canopy.ink)
                                Text(nutrient.unit)
                                    .foregroundStyle(Canopy.secondary)
                                    .frame(minWidth: 26, alignment: .leading)
                            }
                        }
                    } else {
                        LabeledContent(nutrient.name) {
                            CanopyNumberField(
                                title: nutrient.name, unit: nutrient.unit, value: value(for: nutrient),
                                focus: $focus, field: .nutrient(nutrient.key)
                            )
                        }
                        .contentShape(.rect)
                        .onTapGesture { focus = .nutrient(nutrient.key) }
                    }
                }
            }

            if meal != nil {
                CanopyMealRows(meal: Binding(get: { meal ?? .snack }, set: { meal = $0 }), detail: mealDetail)
            }

            if !amountScales {
                servingRows
            }

            if let phoneSource { CanopyPhoneSourceRow(source: phoneSource) }
            if onAddDetails != nil {
                Button("Tell AI more", systemImage: "sparkles") { isAddingDetails = true }
                    .labelStyle(CanopyWrappingLabel())
                    .canopyTap(.borderless)
                    .padding(.top, 8)
            }
            if let onSaveFood {
                Button {
                    onSaveFood(namedPortion)
                    hasSaved = true
                } label: {
                    Label(hasSaved ? "Saved to your foods" : "Save to my foods", systemImage: hasSaved ? "checkmark" : "bookmark")
                }
                .labelStyle(CanopyWrappingLabel())
                .buttonStyle(.borderless)
                .disabled(hasSaved || !hasNutrition)
                .padding(.top, 8)
            }
            if let onDelete {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    onDelete()
                    dismiss()
                }
                .buttonStyle(.borderless)
                .tint(.red)
                .foregroundStyle(.red)
            }
        }
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(
                title: action.title(calories: portion.calories, meal: meal),
                shortTitle: action.title(calories: portion.calories, meal: nil),
                onNext: nextField.map { next in { focus = next } }
            ) {
                onDone(namedPortion, meal)
                dismiss()
            }
            .disabled(!hasNutrition || isZeroTyped)
        }
        .sheet(isPresented: $isAddingDetails) {
            AIDetailsSheet(title: "Tell AI more") { onAddDetails?($0, namedPortion) }
        }
        .onAppear { if !hasNutrition { focus = .calories } }
        .canopyUnsavedChanges(hasChanges)
    }

    // MARK: - Nutrition

    private var nutritionHeader: some View {
        VStack(spacing: 14) {
            VStack(spacing: 0) {
                CanopyNumberTextField(title: "Calories", value: value($portion.food.calories), focus: $focus, field: .calories)
                    .canopyBigNumber(56)
                    .multilineTextAlignment(.center)
                Text("calories").foregroundStyle(Canopy.headSecondary)
            }
            .padding(.top, 6)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
            .modifier(CanopyHeaderField(isFocused: focus == .calories) { focus = .calories })

            if !nutrients.isEmpty {
                CanopyStackingRow(spacing: 10, stackedAlignment: .center, stackedSpacing: 10) {
                    ForEach(nutrients.prefix(3)) { nutrient in
                        Group {
                            if typeSize.isAccessibilitySize {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(nutrient.name)
                                        .foregroundStyle(Canopy.headSecondary)
                                        .minimumScaleFactor(0.5)
                                        .accessibilityHidden(true)
                                    Spacer(minLength: 0)
                                    headerNumber(nutrient).layoutPriority(1)
                                }
                                .padding(.horizontal, 10)
                            } else {
                                VStack(spacing: 3) {
                                    headerNumber(nutrient)
                                    HStack(spacing: 5) {
                                        Circle().fill(Canopy.nutrient(nutrient.key)).frame(width: 7, height: 7)
                                        Text(nutrient.name).font(.footnote).foregroundStyle(Canopy.headSecondary)
                                    }
                                    .accessibilityHidden(true)
                                }
                            }
                        }
                        .lineLimit(1)
                        // A text field shrinks even when it has room.
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.8)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity)
                        .modifier(CanopyTypedField(isTyped: nutrient.key != NetCarbs.key, isFocused: focus == .nutrient(nutrient.key)) {
                            focus = .nutrient(nutrient.key)
                        })
                    }
                }
            }
        }
        .foregroundStyle(.white)
    }

    /// One nutrient's number in the header, typed in place.
    private func headerNumber(_ nutrient: NutrientDefinition) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if nutrient.key == NetCarbs.key {
                // The same field, so it's drawn like the ones beside it, but it can't be typed in.
                CanopyNumberTextField(
                    title: nutrient.name, value: .constant(netCarbs),
                    focus: $focus, field: .nutrient(nutrient.key)
                )
                .modifier(CanopyHeaderNumberFont())
                .allowsHitTesting(false)
                .accessibilityRepresentation { Text("\(nutrient.name), \(netCarbs)") }
            } else {
                CanopyNumberTextField(
                    title: nutrient.name, value: value(for: nutrient),
                    focus: $focus, field: .nutrient(nutrient.key)
                )
                .modifier(CanopyHeaderNumberFont())
            }
            Text(nutrient.unit).font(.subheadline).foregroundStyle(Canopy.headSecondary)
        }
    }

    private var netCarbs: Int { portion.nutrients.nutrient(NetCarbs.key) ?? 0 }

    private func value(for nutrient: NutrientDefinition) -> Binding<Int> {
        value(Binding(
            get: { portion.food.nutrients[nutrient.key] ?? 0 },
            set: {
                portion.food.nutrients.setNutrient(nutrient.key, to: $0)
                portion.food.estimatedNutrients?.removeAll { $0 == nutrient.key }
            }
        ))
    }

    // MARK: - Serving

    /// Always open for a saved food, and tucked away for foods logged or added to a recipe by hand.
    @ViewBuilder
    private var servingRows: some View {
        if action == .saveFood {
            CanopySectionTitle(title: "Serving size")
            servingControls
        } else {
            servingToggle
            if showsServing { servingControls }
        }
    }

    private var servingToggle: some View {
        Button {
            focus = nil
            withAnimation(.snappy) { showsServing.toggle() }
        } label: {
            HStack(spacing: 8) {
                CanopyRow(title: "Serving size", value: CanopyUnit(servingUnit).text(portion.food.servingAmount))
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(showsServing ? 180 : 0))
                    .accessibilityHidden(true)
            }
        }
        .canopyTap(.plain)
        .accessibilityHint(showsServing ? "Hides the serving size" : "Changes the serving size")
        .padding(.top, 8)
    }

    @ViewBuilder
    private var servingControls: some View {
        CanopyAmountControl(
            amount: Binding(
                get: { portion.food.servingAmount },
                set: { portion.setServingSize($0, keepingOneServing: true) }
            ),
            unit: servingUnit,
            isZeroTyped: $isZeroTyped
        )
        .listRowSeparator(.hidden)
        unitRow
    }

    private var unitRow: some View {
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
    }

    /// Shows a stored value at the chosen amount, and stores what is typed the same way.
    private func value(_ stored: Binding<Double>) -> Binding<Int> {
        Binding(
            get: { Int((stored.wrappedValue * portion.scale).rounded()) },
            set: { stored.wrappedValue = Double($0) / max(portion.scale, 0.0001) }
        )
    }
}

/// Marks a number in the navy header as one to type in.
private struct CanopyHeaderField: ViewModifier {
    let isFocused: Bool
    let onTap: () -> Void

    func body(content: Content) -> some View {
        content
            .background(Color.white.opacity(isFocused ? 0.16 : 0.09), in: .rect(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Canopy.arc, lineWidth: 2)
                    .opacity(isFocused ? 1 : 0)
            }
            .contentShape(.rect)
            .onTapGesture(perform: onTap)
            .animation(.snappy(duration: 0.2), value: isFocused)
    }
}

/// A field with a number shrinks when it is allowed to, but its placeholder zero doesn't, so the zero looked bigger.
/// This is the shrunken size, with no shrinking.
private struct CanopyHeaderNumberFont: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content
            .font((typeSize.isAccessibilitySize ? Font.title3 : .callout).weight(.semibold))
            .minimumScaleFactor(1)
            .fixedSize()
    }
}

/// A number in the header, boxed only when it can be typed.
private struct CanopyTypedField: ViewModifier {
    let isTyped: Bool
    let isFocused: Bool
    let onTap: () -> Void

    func body(content: Content) -> some View {
        if isTyped { content.modifier(CanopyHeaderField(isFocused: isFocused, onTap: onTap)) } else { content }
    }
}

// MARK: - Pieces shared by the food screens

/// Calories and the first three nutrients on navy.
struct CanopyFoodHeader: View {
    let calories: Int
    var caption = "calories"
    let values: [String: Int]
    let nutrients: [NutrientDefinition]
    /// Shows the calories itself, when they can be changed.
    var changer: CanopyServingButton?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 18) {
            if let changer { changer } else { CanopyFoodTotal(calories: calories, caption: caption) }
            if !nutrients.isEmpty, typeSize.isAccessibilitySize {
                // One line each, so the food itself isn't pushed off the screen.
                VStack(spacing: 6) {
                    ForEach(nutrients.prefix(3)) { nutrient in
                        CanopyFittingRow {
                            Text(nutrient.name).foregroundStyle(Canopy.headSecondary)
                        } trailing: {
                            Text("\(values.nutrient(nutrient.key) ?? 0) \(nutrient.unit)")
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } else if !nutrients.isEmpty {
                HStack(spacing: 12) {
                    ForEach(nutrients.prefix(3)) { nutrient in
                        VStack(spacing: 4) {
                            HStack(spacing: 6) {
                                Circle().fill(Canopy.nutrient(nutrient.key)).frame(width: 7, height: 7)
                                Text("\(values.nutrient(nutrient.key) ?? 0) \(nutrient.unit)")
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

/// The big number at the top of a food's page.
struct CanopyFoodTotal: View {
    let calories: Int
    var caption = "calories"
    /// Draws the box that typed numbers have, for when tapping it changes the calories.
    var isBoxed = false

    var body: some View {
        VStack(spacing: 0) {
            Text(calories.formatted())
                .canopyBigNumber(52)
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(calories)))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption).foregroundStyle(Canopy.headSecondary)
        }
        .padding(.top, isBoxed ? 6 : 0)
        .padding(.bottom, isBoxed ? 12 : 0)
        .frame(maxWidth: isBoxed ? .infinity : nil)
        .background(Color.white.opacity(isBoxed ? 0.09 : 0), in: .rect(cornerRadius: 18, style: .continuous))
        // Off the name above it.
        .padding(.top, isBoxed ? 8 : 0)
        .contentShape(.rect)
    }
}

struct CanopyMealPicker: View {
    /// Nil when the foods go to different meals.
    @Binding var meal: MealGroup?

    init(meal: Binding<MealGroup?>) { _meal = meal }
    init(meal: Binding<MealGroup>) { _meal = Binding(meal) }

    var body: some View {
        Picker("Meal", selection: $meal) {
            ForEach(MealGroup.logDisplayOrder) { Text($0.title).tag(Optional($0)) }
        }
        .canopySegmented()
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
            CanopyNumberField(title: title, unit: unit, value: $value, focus: $isTyping, field: true)
        }
        .contentShape(.rect)
        .onTapGesture { isTyping = true }
    }
}

/// A whole number typed in place, followed by its unit.
struct CanopyNumberField<Field: Hashable>: View {
    let title: String
    let unit: String
    @Binding var value: Int
    let focus: FocusState<Field>.Binding
    let field: Field
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            CanopyNumberTextField(title: title, value: $value, focus: focus, field: field)
                .multilineTextAlignment(.trailing)
                // Fixed on dark pages, where the field itself can be light to match the keyboard.
                .foregroundStyle(colorScheme == .dark ? Canopy.darkInk : Canopy.ink)
            Text(unit)
                .foregroundStyle(Canopy.secondary)
                .frame(minWidth: 26, alignment: .leading)
        }
    }
}

/// The number itself, in whatever font and colour surrounds it. Zero shows as a placeholder.
struct CanopyNumberTextField<Field: Hashable>: View {
    let title: String
    @Binding var value: Int
    let focus: FocusState<Field>.Binding
    let field: Field
    @State private var text = ""
    @Environment(\.colorScheme) private var colorScheme

    private var isTyping: Bool { focus.wrappedValue == field }

    var body: some View {
        TextField("0", text: $text, prompt: colorScheme == .dark ? Text("0").foregroundStyle(.white.opacity(0.3)) : nil)
            .canopyKeyboardMatchesPhone()
            .keyboardType(.numberPad)
            .monospacedDigit()
            .focused(focus, equals: field)
            .accessibilityLabel(title)
            .onAppear { text = shown(value) }
            .onChange(of: value) { _, new in
                if !isTyping { text = shown(new) }
            }
            .onChange(of: text) { _, new in
                guard isTyping else { return }
                let number = min(Int(new.filter(\.isNumber)) ?? 0, 99_999)
                // Selecting or retyping the same number must not round what is stored.
                if number != value { value = number }
            }
            .onChange(of: isTyping) { _, typing in
                if typing { selectNumber() } else { text = shown(value) }
            }
    }

    private func shown(_ value: Int) -> String { value == 0 ? "" : "\(value)" }

    /// Selected, so typing replaces the number.
    private func selectNumber() {
        guard !text.isEmpty else { return }
        Task {
            // A tap places the cursor after focus arrives.
            try? await Task.sleep(for: .milliseconds(50))
            guard isTyping else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
        }
    }
}

/// The one main action, floating at the bottom. It rides above the keyboard, so while typing it also holds the
/// way on to the next number or out of the keyboard, rather than a second bar with its own Done button.
struct CanopyMainButton: View {
    let title: String
    /// Used at accessibility text sizes, where the full title would be long and shrunken.
    var shortTitle: String?
    /// Moves to the next number. Nil when there is none, which offers to hide the keyboard instead.
    var onNext: (() -> Void)?
    let action: () -> Void

    @State private var isKeyboardUp = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.canopyCard) private var card

    var body: some View {
        HStack(spacing: 10) {
            if isKeyboardUp {
                Button {
                    if let onNext { onNext() } else { hideKeyboard() }
                } label: {
                    Group {
                        if onNext != nil {
                            Text("Next")
                        } else {
                            Image(systemName: "keyboard.chevron.compact.down").accessibilityLabel("Hide keyboard")
                        }
                    }
                    .font(.headline)
                    .foregroundStyle(Canopy.ink)
                    .frame(minWidth: 40)
                    .padding(.vertical, 6)
                }
                .canopyTap(.glass)
                // Works even while the main action is waiting for something to be typed.
                .environment(\.isEnabled, true)
                .transition(.opacity)
            }
            Button(action: action) {
                CanopyActionText(title: (typeSize.isAccessibilitySize ? shortTitle : nil) ?? title)
                    .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 48 : nil)
                    .padding(.vertical, 6)
            }
            .canopyTap(.glassProminent)
            .tint(Canopy.button)
        }
        // It floats over the page, so it stays small enough to see past.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 20)
        .padding(.bottom, card == nil ? 8 : 18)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { event in
            guard let end = event.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let screen = (event.object as? UIScreen)?.bounds.height ?? end.maxY
            // An iPad can leave a thin bar of shortcuts behind, which isn't a keyboard to hide.
            let isUp = end.height > 120 && screen - end.minY > 120
            if isUp != isKeyboardUp { withAnimation(.snappy) { isKeyboardUp = isUp } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.snappy) { isKeyboardUp = false }
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// A button title whose number rolls while the words around it stay still.
struct CanopyActionText: View {
    let title: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            Text(title)
                .font(.headline)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
        } else {
            line
        }
    }

    @ViewBuilder
    private var line: some View {
        let start = title.firstIndex(where: \.isNumber) ?? title.endIndex
        let end = title.lastIndex(where: \.isNumber).map { title.index(after: $0) } ?? title.endIndex
        HStack(spacing: 0) {
            // Left out when empty, so titles without a number are a single text.
            if start > title.startIndex { Text(title[..<start]).contentTransition(.identity) }
            if start < end {
                Text(title[start..<end])
                    .contentTransition(.numericText())
                    // The space before a number is drawn narrower than the ones between words.
                    .padding(.leading, start > title.startIndex ? 1.5 : 0)
            }
            if end < title.endIndex { Text(title[end...]).contentTransition(.identity) }
        }
        .font(.headline)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

/// Wraps a screen shown on its own, with a close button. Asks first when the screen reports `canopyUnsavedChanges`.
struct CanopySheet<Content: View>: View {
    var closesWithDone = false
    /// Only as tall as its rows, on an iPad.
    var isCard = false
    var onClose: (() -> Void)?
    @ViewBuilder let content: Content
    @State private var hasChanges = false
    @State private var isConfirmingDiscard = false
    @State private var card = CanopyCard()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content.toolbar {
                ToolbarItem(placement: closesWithDone ? .confirmationAction : .cancellationAction) {
                    Button(closesWithDone ? "Done" : "Cancel", systemImage: closesWithDone ? "checkmark" : "xmark") {
                        Haptics.impact(.light)
                        if hasChanges { isConfirmingDiscard = true } else { close() }
                    }
                }
            }
        }
        .tint(Canopy.accent)
        .environment(\.canopyPad, nil)
        .environment(\.canopyHasUnsavedChanges, $hasChanges)
        .interactiveDismissDisabled(hasChanges)
        .onBlockedSheetSwipe {
            if hasChanges { isConfirmingDiscard = true }
        }
        .canopyCard(isCard ? card : nil)
        .alert("Discard changes?", isPresented: $isConfirmingDiscard) {
            Button("Discard", role: .destructive, action: close)
            Button("Keep editing", role: .cancel) {}
        }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
}

extension View {
    /// A sheet that starts over for each item. SwiftUI keeps the old page's state when another item is opened
    /// while the sheet is still sliding away, which showed the recipe opened before instead of the one tapped.
    func canopySheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { content($0).id($0.id) }
    }
}
