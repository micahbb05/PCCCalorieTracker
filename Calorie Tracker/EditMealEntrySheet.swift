import SwiftUI

struct EditMealEntrySheet: View {
    let entry: MealEntry
    let editableNutrients: [NutrientDefinition]
    let trackedNutrientKeys: [String]
    let initialMealGroup: MealGroup
    let surfacePrimary: Color
    let surfaceSecondary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onSave: (MealEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var nameText: String
    @State private var caloriesText: String
    @State private var nutrientTexts: [String: String]
    @State private var preservedHiddenNutrients: [String: Int]
    @State private var mealGroup: MealGroup
    @State private var servingAmountOverride: Double?
    @State private var loggedCountOverride: Int?
    @State private var isKeyboardVisible = false
    @State private var isServingAdjustmentPresented = false
    @FocusState private var focusedField: EditField?

    private enum EditField: Hashable {
        case name
        case calories
    }

    init(
        entry: MealEntry,
        editableNutrients: [NutrientDefinition],
        trackedNutrientKeys: [String],
        initialMealGroup: MealGroup,
        surfacePrimary: Color,
        surfaceSecondary: Color,
        textPrimary: Color,
        textSecondary: Color,
        accent: Color,
        onSave: @escaping (MealEntry) -> Void
    ) {
        self.entry = entry
        self.editableNutrients = editableNutrients
        self.trackedNutrientKeys = trackedNutrientKeys
        self.initialMealGroup = initialMealGroup
        self.surfacePrimary = surfacePrimary
        self.surfaceSecondary = surfaceSecondary
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.accent = accent
        self.onSave = onSave
        _nameText = State(initialValue: entry.name)
        _caloriesText = State(initialValue: entry.calories == 0 ? "" : "\(entry.calories)")
        _mealGroup = State(initialValue: initialMealGroup)
        _nutrientTexts = State(initialValue: editableNutrients.reduce(into: [:]) { partialResult, nutrient in
            let value = entry.nutrientValues[nutrient.key] ?? 0
            partialResult[nutrient.key] = value == 0 ? "" : "\(value)"
        })
        let editableKeys = Set(editableNutrients.map(\.key))
        _preservedHiddenNutrients = State(initialValue: entry.nutrientValues.filter { !editableKeys.contains($0.key) })
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: AppTheme.sheetBackgroundGradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissKeyboard()
                }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Button {
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.left")
                                    .font(.caption.weight(.bold))
                                Text("Cancel")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(surfacePrimary.opacity(0.94))
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .stroke(textSecondary.opacity(0.14), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)

                        Spacer()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Edit Entry")
                            .font(.system(size: 32, weight: .bold, design: .default))
                            .foregroundStyle(textPrimary)
                        Text("Adjust food name, calories, and nutrients.")
                            .font(.subheadline)
                            .foregroundStyle(textSecondary)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        labeledField("Food name") {
                            TextField("Food name", text: $nameText)
                                .focused($focusedField, equals: .name)
                                .submitLabel(.next)
                                .onSubmit {
                                    focusedField = .calories
                                }
                                .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                        }

                        labeledField("Calories") {
                            TextField("Calories", text: $caloriesText)
                                .keyboardType(.numberPad)
                                .focused($focusedField, equals: .calories)
                                .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                        }

                        labeledField("Meal Group") {
                            Picker("Meal Group", selection: $mealGroup) {
                                ForEach(MealGroup.allCases) { group in
                                    Text(group.title).tag(group)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        if !editableNutrients.isEmpty {
                            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                                ForEach(Array(stride(from: 0, to: editableNutrients.count, by: 2)), id: \.self) { startIndex in
                                    GridRow {
                                        if startIndex + 1 < editableNutrients.count {
                                            nutrientGridCell(at: startIndex)
                                            nutrientGridCell(at: startIndex + 1)
                                        } else {
                                            nutrientGridCell(at: startIndex)
                                                .gridCellColumns(2)
                                        }
                                    }
                                }
                            }
                        }

                        if canAdjustServing {
                            Button {
                                focusedField = nil
                                dismissKeyboard()
                                isServingAdjustmentPresented = true
                                Haptics.impact(.light)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "slider.horizontal.3")
                                    Text("Adjust Serving")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                            }
                            .buttonStyle(.bordered)
                            .tint(accent)
                            .disabled(currentEntryDraft == nil)
                        }

                        if let errorText = validationError {
                            Text(errorText)
                                .font(.caption)
                                .foregroundStyle(Color.red)
                        }
                    }
                    .padding(18)
                    .cardStyle(surface: surfacePrimary, stroke: textSecondary.opacity(0.18))
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                save()
            } label: {
                Text("Save Changes")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(!canSave)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(
                ZStack {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                    LinearGradient(
                        colors: [surfacePrimary.opacity(0.24), surfacePrimary.opacity(0.96)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .ignoresSafeArea(edges: .bottom)
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
            let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
            let visibleHeight = max(0, UIScreen.main.bounds.maxY - endFrame.minY)
            isKeyboardVisible = visibleHeight > 20
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .onDisappear {
            isKeyboardVisible = false
        }
        .interactiveDismissDisabled(isKeyboardVisible)
        .sheet(isPresented: $isServingAdjustmentPresented) {
            if let draft = currentEntryDraft, canAdjustServing {
                MealEntryServingAdjustmentSheet(
                    entry: draft,
                    surfacePrimary: surfacePrimary,
                    surfaceSecondary: surfaceSecondary,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                    accent: accent,
                    trackedNutrientKeys: trackedNutrientKeys
                ) { adjustedEntry in
                    applyAdjustedEntry(adjustedEntry)
                } onDismiss: {
                    isServingAdjustmentPresented = false
                }
            }
        }
    }

    private var parsedCalories: Int? {
        parseInput(caloriesText)
    }

    private var canAdjustServing: Bool {
        guard let servingAmount = entry.servingAmount,
              servingAmount > 0,
              let servingUnit = resolvedServingUnit else {
            return false
        }
        return !servingUnit.isEmpty
    }

    private var parsedNutrients: [String: Int]? {
        var result: [String: Int] = [:]
        for nutrient in editableNutrients {
            guard let parsed = parseInput(nutrientTexts[nutrient.key] ?? "") else {
                return nil
            }
            result[nutrient.key] = parsed
        }
        return result
    }

    private var editableNutrientKeys: Set<String> {
        Set(editableNutrients.map(\.key))
    }

    private var currentEntryDraft: MealEntry? {
        guard let calories = parsedCalories, let nutrients = parsedNutrients else {
            return nil
        }
        let mergedNutrients = preservedHiddenNutrients.merging(nutrients) { _, new in new }
        return MealEntry(
            id: entry.id,
            name: nameText,
            calories: calories,
            nutrientValues: mergedNutrients,
            loggedCount: effectiveLoggedCount,
            servingAmount: effectiveServingAmount,
            servingUnit: resolvedServingUnit,
            loggedRecipe: entry.loggedRecipe,
            createdAt: entry.createdAt,
            mealGroup: mealGroup
        )
    }

    private var resolvedServingUnit: String? {
        let normalizedUnit = (entry.servingUnit ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return normalizedUnit.isEmpty ? nil : normalizedUnit
    }

    private var effectiveServingAmount: Double? {
        servingAmountOverride ?? entry.servingAmount
    }

    private var effectiveLoggedCount: Int? {
        if let loggedCountOverride {
            return loggedCountOverride
        }
        return entry.loggedCount
    }

    private var canSave: Bool {
        guard parsedCalories != nil, let nutrients = parsedNutrients else {
            return false
        }
        let total = (parsedCalories ?? 0) + nutrients.values.reduce(0, +)
        return total > 0
    }

    private var validationError: String? {
        let hasAnyText = !nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !caloriesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            nutrientTexts.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        guard hasAnyText else {
            return nil
        }
        guard parsedCalories != nil, parsedNutrients != nil else {
            return "Use non-negative whole numbers."
        }
        return canSave ? nil : "Enter calories or nutrients above 0."
    }

    private func nutrientBinding(for key: String) -> Binding<String> {
        Binding(
            get: { nutrientTexts[key] ?? "" },
            set: { nutrientTexts[key] = $0 }
        )
    }

    private func labeledField<Content: View>(_ title: String, spacing: CGFloat = 6, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
            content()
        }
    }

    @ViewBuilder
    private func nutrientGridCell(at index: Int) -> some View {
        let nutrient = editableNutrients[index]
        let label = nutrient.unit.uppercased() == "CALORIES" ? nutrient.name : "\(nutrient.name) (\(nutrient.unit))"
        labeledField(label, spacing: 8) {
            TextField(label, text: nutrientBinding(for: nutrient.key))
                .keyboardType(.numberPad)
                .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func parseInput(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return 0
        }
        guard let value = Int(trimmed), value >= 0 else {
            return nil
        }
        return value
    }

    private func save() {
        guard let calories = parsedCalories, let nutrients = parsedNutrients else {
            return
        }
        var mergedNutrients = preservedHiddenNutrients.merging(nutrients) { _, new in new }

        let updatedEntry = MealEntry(
            id: entry.id,
            name: nameText,
            calories: calories,
            nutrientValues: mergedNutrients,
            loggedCount: effectiveLoggedCount,
            servingAmount: effectiveServingAmount,
            servingUnit: resolvedServingUnit,
            loggedRecipe: entry.loggedRecipe,
            createdAt: entry.createdAt,
            mealGroup: mealGroup
        )

        focusedField = nil
        dismissKeyboard()
        onSave(updatedEntry)
        dismiss()
    }

    private func applyAdjustedEntry(_ adjustedEntry: MealEntry) {
        caloriesText = adjustedEntry.calories > 0 ? "\(adjustedEntry.calories)" : ""
        preservedHiddenNutrients = adjustedEntry.nutrientValues.filter { !editableNutrientKeys.contains($0.key) }
        for nutrient in editableNutrients {
            let value = adjustedEntry.nutrientValues[nutrient.key] ?? 0
            nutrientTexts[nutrient.key] = value == 0 ? "" : "\(value)"
        }
        servingAmountOverride = adjustedEntry.servingAmount
        loggedCountOverride = adjustedEntry.loggedCount
        isServingAdjustmentPresented = false
        Haptics.notification(.success)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

private struct MealEntryServingAdjustmentSheet: View {
    let entry: MealEntry
    let surfacePrimary: Color
    let surfaceSecondary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let trackedNutrientKeys: [String]
    let onConfirm: (MealEntry) -> Void
    let onDismiss: () -> Void

    @State private var selectedMultiplierValue = 1.0
    @State private var selectedServingBaselineAmount = 1.0
    @State private var selectedServingAmountText = ""
    @State private var isUpdatingServingTextFromSlider = false
    @State private var isServingKeyboardVisible = false
    @FocusState private var isServingAmountFieldFocused: Bool

    private let minMultiplier = 0.25
    private let maxMultiplier = 1.75
    private let multiplierStep = 0.25

    private var baselineServingAmount: Double {
        max(entry.servingAmount ?? Double(max(entry.loggedCount ?? 1, 1)), 0.01)
    }

    private var effectiveMultiplier: Double {
        let selectedAmount = roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue)
        return max(selectedAmount / baselineServingAmount, 0.01)
    }

    private var selectedAmount: Double {
        max(roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue), 0.01)
    }

    private var displayedServingUnit: String {
        let normalizedUnit = (entry.servingUnit ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return normalizedUnit.isEmpty ? "serving" : normalizedUnit
    }

    private var isCountBased: Bool {
        let normalizedUnit = displayedServingUnit
        let countUnits: Set<String> = [
            "piece", "pieces",
            "slice", "slices",
            "nugget", "nuggets",
            "sandwich", "sandwiches",
            "burger", "burgers",
            "taco", "tacos",
            "burrito", "burritos",
            "wrap", "wraps",
            "quesadilla", "quesadillas",
            "cookie", "cookies",
            "chip", "chips",
            "gummy", "gummies"
        ]
        return countUnits.contains(normalizedUnit)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: AppTheme.sheetBackgroundGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            let currentServingQuantity = baselineServingAmount
                            let currentServingLabel = formatServingSelectorAmount(currentServingQuantity)
                            let currentServingUnit = inflectServingUnitToken(displayedServingUnit, quantity: currentServingQuantity)

                            Text("Adjust Serving")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)

                            Text(entry.name)
                                .font(.system(size: 28, weight: .bold, design: .default))
                                .foregroundStyle(textPrimary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)

                            Text("Base serve: \(currentServingLabel) \(currentServingUnit)")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)
                        }

                        if isCountBased {
                            countServingControl
                        } else {
                            sliderServingControl
                        }

                        ServingNutrientGridCard(
                            title: "Updated Nutrition",
                            calories: entry.calories,
                            nutrientValues: entry.nutrientValues,
                            multiplier: effectiveMultiplier,
                            trackedNutrientKeys: trackedNutrientKeys,
                            displayedNutrientKeys: nil,
                            surface: surfacePrimary.opacity(0.95),
                            stroke: textSecondary.opacity(0.18),
                            titleColor: textPrimary,
                            labelColor: textSecondary,
                            valueColor: textPrimary
                        )
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .padding(.bottom, 120)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    confirmSelection()
                } label: {
                    Text("Use Adjusted Serving")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .background(
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        LinearGradient(
                            colors: [surfacePrimary.opacity(0.24), surfacePrimary.opacity(0.96)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .ignoresSafeArea(edges: .bottom)
                )
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onDismiss() } label: {
                        Image(systemName: "chevron.left")
                    }
                    .foregroundStyle(textPrimary)
                }
            }
            .onAppear {
                isServingKeyboardVisible = false
                isServingAmountFieldFocused = false
                initializeState()
            }
            .onDisappear {
                isServingKeyboardVisible = false
            }
            .onChange(of: selectedMultiplierValue) { _, _ in
                if !isServingAmountFieldFocused {
                    syncAmountText()
                }
            }
            .onChange(of: selectedServingBaselineAmount) { _, _ in
                if !isServingAmountFieldFocused {
                    syncAmountText()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
                let visibleHeight = max(0, UIScreen.main.bounds.maxY - endFrame.minY)
                isServingKeyboardVisible = visibleHeight > 20
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isServingKeyboardVisible = false
            }
            .onChange(of: selectedServingAmountText) { _, newValue in
                if isCountBased {
                    applyTypedCountServing(newValue)
                } else {
                    applyTypedServing(text: newValue)
                }
            }
            .interactiveDismissDisabled(isServingKeyboardVisible)
        }
    }

    private var sliderServingControl: some View {
        let minAmount = formatServingSelectorAmount(selectedServingBaselineAmount * minMultiplier)
        let maxAmount = formatServingSelectorAmount(selectedServingBaselineAmount * maxMultiplier)
        let displayUnit = isGramUnit(displayedServingUnit) ? "g" : displayedServingUnit
        let minUnit = inflectServingUnitToken(displayUnit, quantity: selectedServingBaselineAmount * minMultiplier)
        let maxUnit = inflectServingUnitToken(displayUnit, quantity: selectedServingBaselineAmount * maxMultiplier)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(minAmount) \(minUnit)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textSecondary)
                Spacer()
                Text("\(maxAmount) \(maxUnit)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textSecondary)
            }

            HorizontalServeSlider(
                value: $selectedMultiplierValue,
                range: minMultiplier...maxMultiplier,
                step: multiplierStep
            ) {
                Haptics.selection()
            }
            .frame(height: 52)

            VStack(alignment: .leading, spacing: 8) {
                Text("Serve")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textSecondary)

                TextField("", text: $selectedServingAmountText)
                    .keyboardType(.decimalPad)
                    .focused($isServingAmountFieldFocused)
                    .padding(.trailing, 52)
                    .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                    .overlay(alignment: .trailing) {
                        Text(inflectedTextFieldUnit(for: displayedServingUnit, amountText: selectedServingAmountText))
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(textSecondary)
                            .padding(.trailing, 14)
                            .allowsHitTesting(false)
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(surfacePrimary.opacity(0.94))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(textSecondary.opacity(0.12), lineWidth: 1)
            )
        }
    }

    private var countServingControl: some View {
        let quantity = max(roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue), 0.25)
        let unit = inflectCountUnitToken(displayedServingUnit, quantity: quantity)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Quantity")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)

            HStack(spacing: 18) {
                Button {
                    setCountQuantity(nextDecrementCount(from: quantity))
                    Haptics.selection()
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title2)
                }
                .foregroundStyle(quantity > 0.25 ? accent : textSecondary.opacity(0.5))
                .disabled(quantity <= 0.25)

                TextField("", text: $selectedServingAmountText)
                    .font(.headline.weight(.semibold))
                    .keyboardType(.decimalPad)
                    .focused($isServingAmountFieldFocused)
                    .multilineTextAlignment(.leading)
                    .frame(width: 102)
                    .padding(.leading, 10)
                    .padding(.vertical, 8)
                    .padding(.trailing, 56)
                    .foregroundStyle(textPrimary)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(surfacePrimary.opacity(0.95))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(textSecondary.opacity(0.18), lineWidth: 1)
                    )
                    .overlay(alignment: .trailing) {
                        Text(unit)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(textSecondary)
                            .padding(.trailing, 10)
                            .allowsHitTesting(false)
                    }

                Button {
                    setCountQuantity(nextIncrementCount(from: quantity))
                    Haptics.selection()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                }
                .foregroundStyle(accent)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(surfacePrimary.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(textSecondary.opacity(0.12), lineWidth: 1)
        )
    }

    private func confirmSelection() {
        let scaledEntry = MealEntry(
            id: entry.id,
            name: entry.name,
            calories: Int((Double(entry.calories) * effectiveMultiplier).rounded()),
            nutrientValues: entry.nutrientValues.mapValues { Int((Double($0) * effectiveMultiplier).rounded()) },
            loggedCount: isCountBased ? (selectedAmount > 1 ? Int(selectedAmount.rounded()) : nil) : nil,
            servingAmount: selectedAmount,
            servingUnit: entry.servingUnit,
            loggedRecipe: entry.loggedRecipe,
            createdAt: entry.createdAt,
            mealGroup: entry.mealGroup
        )
        Haptics.notification(.success)
        onConfirm(scaledEntry)
    }

    private func initializeState() {
        selectedServingBaselineAmount = baselineServingAmount
        selectedMultiplierValue = 1.0
        syncAmountText()
    }

    private func syncAmountText() {
        let amount = formatServingSelectorAmount(selectedServingBaselineAmount * selectedMultiplierValue)
        if selectedServingAmountText != amount {
            isUpdatingServingTextFromSlider = true
            selectedServingAmountText = amount
        }
    }

    private func applyTypedServing(text: String) {
        if isUpdatingServingTextFromSlider { isUpdatingServingTextFromSlider = false; return }
        guard let typedAmount = parsedAmount(text), typedAmount >= 0 else { return }
        let rounded = roundToServingSelectorIncrement(typedAmount)
        let current = roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue)
        if abs(rounded - current) > 0.0005 {
            selectedServingBaselineAmount = rounded
            selectedMultiplierValue = 1.0
        }
    }

    private func applyTypedCountServing(_ text: String) {
        if isUpdatingServingTextFromSlider { isUpdatingServingTextFromSlider = false; return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalizedText = trimmed.replacingOccurrences(of: ",", with: ".")
        guard let parsed = Double(normalizedText), parsed >= 0.25 else { return }
        let rounded = roundToServingSelectorIncrement(parsed)
        let current = roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue)
        if abs(rounded - current) > 0.0005 { setCountQuantity(rounded) }
    }

    private func setCountQuantity(_ quantity: Double) {
        let clamped = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        selectedServingBaselineAmount = clamped
        selectedMultiplierValue = 1.0
        let amount = formatServingSelectorAmount(clamped)
        if selectedServingAmountText != amount {
            isUpdatingServingTextFromSlider = true
            selectedServingAmountText = amount
        }
    }

    private func nextDecrementCount(from quantity: Double) -> Double {
        let normalized = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        return normalized > 1 ? max(1, normalized - 1) : max(0.25, normalized - 0.25)
    }

    private func nextIncrementCount(from quantity: Double) -> Double {
        let normalized = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        return normalized < 1 ? min(1, normalized + 0.25) : min(99, normalized + 1)
    }

    private func parsedAmount(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    private func inflectedTextFieldUnit(for unit: String, amountText: String) -> String {
        let displayUnit = isGramUnit(unit) ? "g" : unit
        guard let amount = Double(amountText), amount >= 0.01 else { return displayUnit }
        return inflectServingUnitToken(displayUnit, quantity: amount)
    }

    private func isGramUnit(_ unit: String) -> Bool {
        let normalized = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "g" || normalized == "gram" || normalized == "grams" || normalized == "grms"
    }
}
