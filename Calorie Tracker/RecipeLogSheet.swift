// Calorie Tracker 2026

import SwiftUI

// MARK: - LogServingContext

private struct LogServingContext: Identifiable {
    let id = UUID()
    var food: QuickAddFood
    let ingredientID: UUID
}

// MARK: - RecipeLogSheet

struct RecipeLogSheet: View {
    let recipe: Recipe
    let quickAddFoods: [QuickAddFood]
    let loggedEntries: [MealEntry]
    let trackedNutrientKeys: [String]
    let surfacePrimary: Color
    let surfaceSecondary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onSearchFoods: (String) async throws -> [QuickAddFood]
    let onLookupBarcode: (String) async throws -> QuickAddFood
    let onLog: (Recipe) -> Void
    let onEdit: (Recipe) -> Void

    private enum LogTotalUnit: String, CaseIterable {
        case grams = "g"
        case ounces = "oz"
    }

    @Environment(\.dismiss) private var dismiss
    @State private var ingredients: [RecipeIngredient]
    @State private var servingContext: LogServingContext?
    @State private var swappingIngredientID: UUID?
    @State private var showingIngredientPicker = false
    @State private var isSharePresented = false
    @State private var shareImage: UIImage?
    @State private var isRenderingShare = false
    @State private var logTotalText = ""
    @State private var logTotalUnit: LogTotalUnit = .grams
    @State private var customServingUnit = "serving"
    @State private var customServingAmount: Double
    @State private var suppressTotalTextScale = false
    @State private var suppressIngredientTotalSync = false
    @State private var keyboardDismissDragInProgress = false
    @FocusState private var isTotalFocused: Bool

    init(
        recipe: Recipe,
        quickAddFoods: [QuickAddFood] = [],
        loggedEntries: [MealEntry] = [],
        trackedNutrientKeys: [String],
        surfacePrimary: Color,
        surfaceSecondary: Color,
        textPrimary: Color,
        textSecondary: Color,
        accent: Color,
        onSearchFoods: @escaping (String) async throws -> [QuickAddFood] = { _ in [] },
        onLookupBarcode: @escaping (String) async throws -> QuickAddFood = { _ in throw URLError(.badURL) },
        onLog: @escaping (Recipe) -> Void,
        onEdit: @escaping (Recipe) -> Void
    ) {
        self.recipe = recipe
        self.quickAddFoods = quickAddFoods
        self.loggedEntries = loggedEntries
        self.trackedNutrientKeys = trackedNutrientKeys
        self.surfacePrimary = surfacePrimary
        self.surfaceSecondary = surfaceSecondary
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.accent = accent
        self.onSearchFoods = onSearchFoods
        self.onLookupBarcode = onLookupBarcode
        self.onLog = onLog
        self.onEdit = onEdit
        _ingredients = State(initialValue: recipe.ingredients)
        _customServingAmount = State(initialValue: recipe.servingAmount)
        _customServingUnit = State(initialValue: recipe.servingUnit)
        _logTotalUnit = State(initialValue: {
            let unit = recipe.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return ["oz", "ounce", "ounces"].contains(unit) ? .ounces : .grams
        }())
    }

    // MARK: - Computed

    private var totalCalories: Int {
        ingredients.reduce(0) { $0 + $1.loggedCalories }
    }

    private var totalNutrients: [String: Int] {
        var result: [String: Int] = [:]
        for ing in ingredients {
            for (k, v) in ing.loggedNutrients { result[k, default: 0] += v }
        }
        return result
    }

    private var adjustedRecipe: Recipe {
        Recipe(
            id: recipe.id,
            name: recipe.name,
            ingredients: ingredients,
            servingAmount: customServingAmount,
            servingUnit: customServingUnit,
            createdAt: recipe.createdAt,
            lastUsedAt: recipe.lastUsedAt
        )
    }

    private var recipeBaseTotal: (value: Double, isWeight: Bool)? {
        normalizedMeasurement(amount: recipe.servingAmount, unit: recipe.servingUnit)
    }

    private var totalPlaceholder: String {
        guard recipeBaseTotal != nil else { return "" }
        return formatServingSelectorAmount(recipe.servingAmount)
    }

    private var displayedLogMeasurementUnit: String {
        if recipeBaseTotal != nil {
            return displayedMeasurementUnit(for: customServingUnit)
        }
        let unit = customServingUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        return unit.isEmpty ? recipe.servingUnit : unit
    }

    private var quantityAmount: Double {
        let norm = logTotalText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if let entered = Double(norm), entered > 0 {
            return roundToServingSelectorIncrement(entered)
        }
        return max(roundToServingSelectorIncrement(customServingAmount), 0.25)
    }

    private func formatMeasurementTotal(_ total: (value: Double, isWeight: Bool)) -> String {
        let v = total.value
        if total.isWeight {
            return v >= 1000
                ? "\(formatServingSelectorAmount(v / 1000)) kg"
                : "\(formatServingSelectorAmount(v)) g"
        } else {
            return v >= 1000
                ? "\(formatServingSelectorAmount(v / 1000)) L"
                : "\(formatServingSelectorAmount(v)) ml"
        }
    }

    private func applyTotalScale() {
        let baseValue = recipeBaseTotal?.value ?? max(recipe.servingAmount, 0.01)
        guard baseValue > 0 else { return }
        let norm = logTotalText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let entered = Double(norm), entered > 0 else { return }

        let enteredInBaseUnit: Double
        if let base = recipeBaseTotal, base.isWeight {
            enteredInBaseUnit = normalizedMeasurement(amount: entered, unit: recipe.servingUnit)?.value
                ?? (logTotalUnit == .ounces ? entered * 28.3495 : entered)
            customServingAmount = entered
            customServingUnit = recipe.servingUnit
        } else if recipeBaseTotal != nil {
            enteredInBaseUnit = normalizedMeasurement(amount: entered, unit: recipe.servingUnit)?.value ?? entered
            customServingAmount = entered
            customServingUnit = recipe.servingUnit
        } else {
            enteredInBaseUnit = entered
            customServingAmount = entered
            customServingUnit = recipe.servingUnit
        }

        let scale = enteredInBaseUnit / baseValue
        suppressIngredientTotalSync = true
        for i in 0..<ingredients.count {
            let storedMult = recipe.ingredients.first(where: { $0.id == ingredients[i].id })?.logMultiplier ?? 1.0
            ingredients[i].logMultiplier = max(0.01, storedMult * scale)
        }
        DispatchQueue.main.async {
            suppressIngredientTotalSync = false
        }
    }

    // MARK: - Body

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
                    VStack(alignment: .leading, spacing: 16) {
                        totalsCard
                        ingredientsCard
                        actionButtons
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(recipe.name)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onEdit(recipe)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
            }
        }
        // Serving sheet: tap ingredient row
        .sheet(item: $servingContext) { ctx in
            QuickAddServingSheetView(
                item: ctx.food,
                initialBaseline: nil,
                initialSlider: nil,
                initialMultiplier: {
                    ingredients.first(where: { $0.id == ctx.ingredientID })?.logMultiplier ?? 1.0
                }(),
                allowsEditing: false,
                allowsZeroServing: true,
                zeroServingConfirmTitle: "Remove from Recipe",
                isSavedToQuickAdd: true,
                showsSaveToQuickAdd: false,
                trackedNutrientKeys: trackedNutrientKeys,
                surfacePrimary: surfacePrimary,
                surfaceSecondary: surfaceSecondary,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                accent: accent,
                onConfirm: { effectiveMultiplier, _, _, baseServingAmount, servingUnit in
                    let finalName = servingContext?.food.name ?? ctx.food.name
                    if effectiveMultiplier <= 0 {
                        removeIngredient(id: ctx.ingredientID)
                        servingContext = nil
                        return
                    }
                    if let idx = ingredients.firstIndex(where: { $0.id == ctx.ingredientID }) {
                        ingredients[idx].logMultiplier = effectiveMultiplier
                        ingredients[idx].name = finalName
                        ingredients[idx] = RecipeIngredient(
                            id: ingredients[idx].id,
                            sourceQuickAddID: ingredients[idx].sourceQuickAddID,
                            name: finalName,
                            baseCalories: ingredients[idx].baseCalories,
                            baseNutrients: ingredients[idx].baseNutrients,
                            baseServingAmount: baseServingAmount,
                            servingUnit: servingUnit,
                            logMultiplier: effectiveMultiplier
                        )
                    }
                    servingContext = nil
                    Haptics.impact(.medium)
                },
                onEdit: {},
                onSaveToQuickAdd: { _ in },
                onDismiss: { servingContext = nil }
            )
        }
        // Add ingredient picker
        .sheet(isPresented: $showingIngredientPicker) {
            IngredientPickerSheet(
                quickAddFoods: quickAddFoods,
                loggedEntries: loggedEntries,
                trackedNutrientKeys: trackedNutrientKeys,
                surfacePrimary: surfacePrimary,
                surfaceSecondary: surfaceSecondary,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                accent: accent,
                onSearchFoods: onSearchFoods,
                onLookupBarcode: onLookupBarcode,
                swappingIngredientID: nil,
                onAdd: { ingredient in
                    withAnimation { ingredients.append(ingredient) }
                }
            )
        }
        // Swap ingredient picker
        .sheet(
            isPresented: Binding(
                get: { swappingIngredientID != nil },
                set: { if !$0 { swappingIngredientID = nil } }
            )
        ) {
            let swapID = swappingIngredientID
            IngredientPickerSheet(
                quickAddFoods: quickAddFoods,
                loggedEntries: loggedEntries,
                trackedNutrientKeys: trackedNutrientKeys,
                surfacePrimary: surfacePrimary,
                surfaceSecondary: surfaceSecondary,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                accent: accent,
                onSearchFoods: onSearchFoods,
                onLookupBarcode: onLookupBarcode,
                swappingIngredientID: swapID,
                onAdd: { ingredient in
                    if let id = swapID, let idx = ingredients.firstIndex(where: { $0.id == id }) {
                        ingredients[idx] = RecipeIngredient(
                            id: id,
                            sourceQuickAddID: ingredient.sourceQuickAddID,
                            name: ingredient.name,
                            baseCalories: ingredient.baseCalories,
                            baseNutrients: ingredient.baseNutrients,
                            baseServingAmount: ingredient.baseServingAmount,
                            servingUnit: ingredient.servingUnit,
                            logMultiplier: ingredient.logMultiplier
                        )
                    }
                    swappingIngredientID = nil
                }
            )
        }
        // Share sheet
        .sheet(isPresented: $isSharePresented) {
            if let image = shareImage {
                ShareSheet(items: [RecipeImageItemSource(image: image, title: recipe.name)])
            }
        }
        .onChange(of: logTotalText) { _, _ in
            if suppressTotalTextScale { suppressTotalTextScale = false; return }
            if logTotalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resetToOriginalServingSize()
                return
            }
            applyTotalScale()
        }
        .onChange(of: logTotalUnit) { oldUnit, newUnit in
            guard !logTotalText.isEmpty else { return }
            let norm = logTotalText.replacingOccurrences(of: ",", with: ".")
            guard let value = Double(norm) else { return }
            suppressTotalTextScale = true
            if oldUnit == .grams && newUnit == .ounces {
                logTotalText = formatServingSelectorAmount(value / 28.3495)
            } else if oldUnit == .ounces && newUnit == .grams {
                logTotalText = formatServingSelectorAmount(value * 28.3495)
            }
        }
        .onChange(of: ingredients) { _, _ in
            guard !suppressIngredientTotalSync else { return }
            syncTotalFromIngredients()
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard value.translation.height > 8 else { return }
                    guard isTotalFocused else { return }
                    keyboardDismissDragInProgress = true
                    isTotalFocused = false
                }
                .onEnded { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        keyboardDismissDragInProgress = false
                    }
                }
        )
        .interactiveDismissDisabled(
            keyboardDismissDragInProgress ||
            isTotalFocused ||
            servingContext != nil ||
            swappingIngredientID != nil ||
            showingIngredientPicker ||
            isSharePresented
        )
    }

    // MARK: - Totals Card

    private var totalsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recipe Totals")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)

            HStack(spacing: 0) {
                macroCell(value: "\(totalCalories)", label: "Calories")
                Divider().frame(height: 32)
                macroCell(value: "\(totalNutrients["g_protein"] ?? 0)g", label: "Protein")
                Divider().frame(height: 32)
                macroCell(value: "\(totalNutrients["g_carbs"] ?? 0)g", label: "Carbs")
                Divider().frame(height: 32)
                macroCell(value: "\(totalNutrients["g_fat"] ?? 0)g", label: "Fat")
            }
            .padding(.vertical, 6)

            if recipeBaseTotal != nil {
                Divider()
                    .overlay(textSecondary.opacity(0.10))

                VStack(alignment: .leading, spacing: 8) {
                    Text("Serving Size")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(textSecondary)

                    measurementServingField(placeholder: totalPlaceholder)
                }

            } else if !ingredients.isEmpty {
                Divider()
                    .overlay(textSecondary.opacity(0.10))

                quantityServingControl
            }
        }
        .padding(18)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    private func measurementServingField(placeholder: String) -> some View {
        TextField(placeholder, text: $logTotalText)
            .keyboardType(.decimalPad)
            .focused($isTotalFocused)
            .font(.system(size: 18, weight: .regular))
            .padding(.trailing, 52)
            .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
            .overlay(alignment: .trailing) {
                Text(displayedLogMeasurementUnit)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(textSecondary)
                    .padding(.trailing, 14)
                    .allowsHitTesting(false)
            }
    }

    private var quantityServingControl: some View {
        let quantity = max(quantityAmount, 0.25)
        let unit = inflectCountUnitToken(displayedLogMeasurementUnit, quantity: quantity)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Quantity")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)

            HStack(spacing: 18) {
                Button {
                    setQuantity(nextDecrementCount(from: quantity))
                    Haptics.selection()
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title2)
                }
                .foregroundStyle(quantity > 0.25 ? accent : textSecondary.opacity(0.5))
                .disabled(quantity <= 0.25)

                TextField(formatServingSelectorAmount(customServingAmount), text: $logTotalText)
                    .font(.title3.weight(.semibold))
                    .keyboardType(.decimalPad)
                    .focused($isTotalFocused)
                    .multilineTextAlignment(.leading)
                    .frame(width: 118)
                    .padding(.leading, 10)
                    .padding(.vertical, 6)
                    .padding(.trailing, 68)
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
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .padding(.trailing, 10)
                            .allowsHitTesting(false)
                    }

                Button {
                    setQuantity(nextIncrementCount(from: quantity))
                    Haptics.selection()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                }
                .foregroundStyle(accent)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // MARK: - Ingredients Card

    private var ingredientsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Ingredients")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(textPrimary)
                Spacer()
                Text("Tap to adjust · swipe to delete")
                    .font(.caption)
                    .foregroundStyle(textSecondary)
            }
            .padding(18)
            .padding(.bottom, 4)

            Divider()
                .overlay(textSecondary.opacity(0.10))
                .padding(.horizontal, 18)

            List {
                ForEach(Array(ingredients.enumerated()), id: \.element.id) { index, ing in
                    logIngredientRow(ing)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(index == ingredients.count - 1 ? .hidden : .visible, edges: .bottom)
                        .listRowSeparatorTint(textSecondary.opacity(0.08))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                removeIngredient(id: ing.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(height: CGFloat(ingredients.count) * 79)

            Button {
                showingIngredientPicker = true
                Haptics.selection()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("Add Ingredient")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    private func removeIngredient(id: UUID) {
        withAnimation { ingredients.removeAll { $0.id == id } }
        Haptics.impact(.light)
    }

    private func logIngredientRow(_ ing: RecipeIngredient) -> some View {
        VStack(spacing: 0) {
            Button {
                let food = QuickAddFood(
                    id: ing.sourceQuickAddID ?? ing.id,
                    name: ing.name,
                    calories: ing.baseCalories,
                    nutrientValues: ing.baseNutrients,
                    servingAmount: ing.baseServingAmount,
                    servingUnit: ing.servingUnit,
                    createdAt: Date()
                )
                servingContext = LogServingContext(food: food, ingredientID: ing.id)
                Haptics.selection()
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    FoodLogIconView(
                        token: FoodIconMLMapper.icon(for: ing.name),
                        accent: accent,
                        size: 28
                    )
                    .frame(width: 36, height: 36)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(ing.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(textPrimary)
                            .lineLimit(1)
                        Text("\(servingLabel(amount: ing.loggedServingAmount, unit: ing.servingUnit)) · \(ing.loggedCalories) cal")
                            .font(.caption)
                            .foregroundStyle(textSecondary)

                        Button {
                            swappingIngredientID = ing.id
                            Haptics.selection()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.2.squarepath")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Swap")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(textSecondary.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.4))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Action Buttons

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                onLog(adjustedRecipe)
                Haptics.notification(.success)
                dismiss()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Log Recipe (\(totalCalories) cal)")
                        .font(.headline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(accent)
                )
            }
            .buttonStyle(.plain)

            Button {
                renderAndShare()
                Haptics.selection()
            } label: {
                HStack(spacing: 10) {
                    if isRenderingShare {
                        ProgressView()
                            .scaleEffect(0.8)
                            .tint(textPrimary)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    Text("Share Recipe")
                        .font(.headline.weight(.semibold))
                }
                .foregroundStyle(textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(surfacePrimary.opacity(0.95))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(textSecondary.opacity(0.20), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(isRenderingShare)
        }
    }

    // MARK: - Helpers

    private func resetToOriginalServingSize() {
        suppressIngredientTotalSync = true
        ingredients = recipe.ingredients
        customServingAmount = recipe.servingAmount
        customServingUnit = recipe.servingUnit
        DispatchQueue.main.async {
            suppressIngredientTotalSync = false
        }
    }

    private func syncTotalFromIngredients() {
        guard let total = recipeBaseTotal else { return }
        suppressTotalTextScale = true

        if total.isWeight {
            customServingAmount = recipe.servingAmount
            logTotalText = formatServingSelectorAmount(recipe.servingAmount)
        } else {
            customServingAmount = recipe.servingAmount
            logTotalText = formatServingSelectorAmount(recipe.servingAmount)
        }

        DispatchQueue.main.async {
            suppressTotalTextScale = false
        }
    }

    private func setQuantity(_ quantity: Double) {
        let clamped = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        customServingAmount = clamped
        logTotalText = formatServingSelectorAmount(clamped)
    }

    private func nextDecrementCount(from quantity: Double) -> Double {
        let n = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        if n <= 0.25 { return 0.25 }
        if n <= 1 { return max(0.25, n - 0.25) }
        return max(1, n.rounded(.down) - (abs(n.rounded(.down) - n) < 0.001 ? 1 : 0))
    }

    private func nextIncrementCount(from quantity: Double) -> Double {
        let n = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        if n < 1 { return n + 0.25 }
        return min(99, n.rounded(.up) + (abs(n.rounded(.up) - n) < 0.001 ? 1 : 0))
    }

    private func macroCell(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(textPrimary)
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func servingLabel(amount: Double, unit: String) -> String {
        let displayUnit = ["g", "gram", "grams", "grms"].contains(unit.lowercased()) ? "g" : unit
        let inflected = inflectServingUnitToken(displayUnit, quantity: amount)
        return "\(formatServingSelectorAmount(amount)) \(inflected)"
    }

    private func normalizedMeasurement(amount: Double, unit: String) -> (value: Double, isWeight: Bool)? {
        normalizedRecipeMeasurement(amount: amount, unit: unit)
    }

    private func displayedMeasurementUnit(for unit: String) -> String {
        guard let measurement = normalizedRecipeMeasurement(amount: 1, unit: unit) else {
            return unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "serving" : unit
        }

        let normalizedUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if measurement.isWeight {
            if ["mg", "milligram", "milligrams"].contains(normalizedUnit) { return "mg" }
            if ["kg", "kilogram", "kilograms"].contains(normalizedUnit) { return "kg" }
            if ["lb", "lbs", "pound", "pounds"].contains(normalizedUnit) { return "lb" }
            return ["oz", "ounce", "ounces"].contains(normalizedUnit) ? "oz" : "g"
        }
        if ["l", "liter", "liters", "litre", "litres"].contains(normalizedUnit) { return "L" }
        if ["cup", "cups"].contains(normalizedUnit) { return "cups" }
        if ["tbsp", "tablespoon", "tablespoons"].contains(normalizedUnit) { return "tbsp" }
        if ["tsp", "teaspoon", "teaspoons"].contains(normalizedUnit) { return "tsp" }
        if ["fl oz", "floz", "fluid ounce", "fluid ounces"].contains(normalizedUnit) { return "fl oz" }
        return "ml"
    }

    @MainActor
    private func renderAndShare() {
        isRenderingShare = true
        Task {
            let card = RecipeShareCard(
                recipe: adjustedRecipe,
                trackedNutrientKeys: trackedNutrientKeys
            )
            let renderer = ImageRenderer(content: card)
            renderer.scale = 3.0
            shareImage = renderer.uiImage
            isRenderingShare = false
            if shareImage != nil {
                isSharePresented = true
            }
        }
    }
}

// MARK: - ShareSheet

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - RecipeImageItemSource

import LinkPresentation

final class RecipeImageItemSource: NSObject, UIActivityItemSource {
    private let image: UIImage
    private let title: String

    init(image: UIImage, title: String) {
        self.image = image
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        image
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        image
    }

    func activityViewControllerLinkMetadata(
        _ activityViewController: UIActivityViewController
    ) -> LPLinkMetadata? {
        let meta = LPLinkMetadata()
        meta.title = title
        meta.imageProvider = NSItemProvider(object: image)
        meta.iconProvider  = NSItemProvider(object: image)
        return meta
    }
}

// MARK: - LoggedRecipeEntryEditSheet

struct LoggedRecipeEntryEditSheet: View {
    let entry: MealEntry
    let recipe: Recipe
    let quickAddFoods: [QuickAddFood]
    let loggedEntries: [MealEntry]
    let onSearchFoods: (String) async throws -> [QuickAddFood]
    let onLookupBarcode: (String) async throws -> QuickAddFood
    let trackedNutrientKeys: [String]
    let surfacePrimary: Color
    let surfaceSecondary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onSave: (MealEntry) -> Void

    private enum EditTotalUnit: String, CaseIterable {
        case grams = "g"
        case ounces = "oz"
    }

    @Environment(\.dismiss) private var dismiss
    @State private var ingredients: [RecipeIngredient]
    @State private var servingContext: LogServingContext?
    @State private var showingIngredientPicker = false
    @State private var mealGroup: MealGroup
    @State private var logTotalText = ""
    @State private var logTotalUnit: EditTotalUnit = .grams
    @State private var customServingAmount: Double
    @State private var customServingUnit: String
    @State private var suppressTotalTextScale = false
    @State private var suppressIngredientTotalSync = false
    @State private var keyboardDismissDragInProgress = false
    @FocusState private var isTotalFocused: Bool

    init(
        entry: MealEntry,
        recipe: Recipe,
        quickAddFoods: [QuickAddFood] = [],
        loggedEntries: [MealEntry] = [],
        onSearchFoods: @escaping (String) async throws -> [QuickAddFood] = { _ in [] },
        onLookupBarcode: @escaping (String) async throws -> QuickAddFood = { _ in throw URLError(.badURL) },
        trackedNutrientKeys: [String],
        surfacePrimary: Color,
        surfaceSecondary: Color,
        textPrimary: Color,
        textSecondary: Color,
        accent: Color,
        onSave: @escaping (MealEntry) -> Void
    ) {
        self.entry = entry
        self.recipe = recipe
        self.quickAddFoods = quickAddFoods
        self.loggedEntries = loggedEntries
        self.onSearchFoods = onSearchFoods
        self.onLookupBarcode = onLookupBarcode
        self.trackedNutrientKeys = trackedNutrientKeys
        self.surfacePrimary = surfacePrimary
        self.surfaceSecondary = surfaceSecondary
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.accent = accent
        self.onSave = onSave
        _ingredients = State(initialValue: recipe.ingredients)
        _mealGroup = State(initialValue: entry.mealGroup)
        _customServingAmount = State(initialValue: recipe.servingAmount)
        _customServingUnit = State(initialValue: recipe.servingUnit)
        _logTotalUnit = State(initialValue: {
            let unit = recipe.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return ["oz", "ounce", "ounces"].contains(unit) ? .ounces : .grams
        }())
    }

    private var totalCalories: Int {
        ingredients.reduce(0) { $0 + $1.loggedCalories }
    }

    private var totalNutrients: [String: Int] {
        var result: [String: Int] = [:]
        for ing in ingredients {
            for (key, value) in ing.loggedNutrients {
                result[key, default: 0] += value
            }
        }
        return result
    }

    private var adjustedRecipe: Recipe {
        Recipe(
            id: recipe.id,
            name: recipe.name,
            ingredients: ingredients,
            servingAmount: customServingAmount,
            servingUnit: customServingUnit,
            createdAt: recipe.createdAt,
            lastUsedAt: recipe.lastUsedAt
        )
    }

    private var recipeBaseTotal: (value: Double, isWeight: Bool)? {
        normalizedRecipeMeasurement(amount: recipe.servingAmount, unit: recipe.servingUnit)
    }

    private var totalPlaceholder: String {
        guard recipeBaseTotal != nil else { return "" }
        return formatServingSelectorAmount(recipe.servingAmount)
    }

    private var displayedLogMeasurementUnit: String {
        if recipeBaseTotal != nil {
            return displayedMeasurementUnit(for: customServingUnit)
        }
        let unit = customServingUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        return unit.isEmpty ? recipe.servingUnit : unit
    }

    private var quantityAmount: Double {
        let normalized = logTotalText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if let entered = Double(normalized), entered > 0 {
            return roundToServingSelectorIncrement(entered)
        }
        return max(roundToServingSelectorIncrement(customServingAmount), 0.25)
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
                    VStack(alignment: .leading, spacing: 16) {
                        totalsCard
                        ingredientsCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 120)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(recipe.name)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(accent)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    saveAdjustedEntry()
                } label: {
                    Text("Save Adjustments")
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
        }
        .sheet(item: $servingContext) { ctx in
            QuickAddServingSheetView(
                item: ctx.food,
                initialBaseline: nil,
                initialSlider: nil,
                initialMultiplier: {
                    ingredients.first(where: { $0.id == ctx.ingredientID })?.logMultiplier ?? 1.0
                }(),
                allowsEditing: false,
                confirmButtonTitle: "Update Ingredient",
                allowsZeroServing: true,
                zeroServingConfirmTitle: "Remove Ingredient",
                isSavedToQuickAdd: true,
                showsSaveToQuickAdd: false,
                trackedNutrientKeys: trackedNutrientKeys,
                surfacePrimary: surfacePrimary,
                surfaceSecondary: surfaceSecondary,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                accent: accent,
                onConfirm: { effectiveMultiplier, _, _, baseServingAmount, servingUnit in
                    if effectiveMultiplier <= 0 {
                        removeIngredient(id: ctx.ingredientID)
                        servingContext = nil
                        return
                    }
                    if let idx = ingredients.firstIndex(where: { $0.id == ctx.ingredientID }) {
                        ingredients[idx] = RecipeIngredient(
                            id: ingredients[idx].id,
                            sourceQuickAddID: ingredients[idx].sourceQuickAddID,
                            name: ingredients[idx].name,
                            baseCalories: ingredients[idx].baseCalories,
                            baseNutrients: ingredients[idx].baseNutrients,
                            baseServingAmount: baseServingAmount,
                            servingUnit: servingUnit,
                            logMultiplier: effectiveMultiplier
                        )
                    }
                    servingContext = nil
                    Haptics.impact(.medium)
                },
                onEdit: {},
                onSaveToQuickAdd: { _ in },
                onDismiss: { servingContext = nil }
            )
        }
        .sheet(isPresented: $showingIngredientPicker) {
            IngredientPickerSheet(
                quickAddFoods: quickAddFoods,
                loggedEntries: loggedEntries,
                trackedNutrientKeys: trackedNutrientKeys,
                surfacePrimary: surfacePrimary,
                surfaceSecondary: surfaceSecondary,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                accent: accent,
                onSearchFoods: onSearchFoods,
                onLookupBarcode: onLookupBarcode,
                swappingIngredientID: nil,
                onAdd: { ingredient in
                    withAnimation { ingredients.append(ingredient) }
                }
            )
        }
        .onChange(of: logTotalText) { _, _ in
            if suppressTotalTextScale {
                suppressTotalTextScale = false
                return
            }
            if logTotalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resetToOriginalServingSize()
                return
            }
            applyTotalScale()
        }
        .onChange(of: logTotalUnit) { oldUnit, newUnit in
            guard !logTotalText.isEmpty else { return }
            let normalized = logTotalText.replacingOccurrences(of: ",", with: ".")
            guard let value = Double(normalized) else { return }
            suppressTotalTextScale = true
            if oldUnit == .grams && newUnit == .ounces {
                logTotalText = formatServingSelectorAmount(value / 28.3495)
            } else if oldUnit == .ounces && newUnit == .grams {
                logTotalText = formatServingSelectorAmount(value * 28.3495)
            }
        }
        .onChange(of: ingredients) { _, _ in
            guard !suppressIngredientTotalSync else { return }
            syncTotalFromIngredients()
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard value.translation.height > 8 else { return }
                    guard isTotalFocused else { return }
                    keyboardDismissDragInProgress = true
                    isTotalFocused = false
                }
                .onEnded { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        keyboardDismissDragInProgress = false
                    }
                }
        )
        .interactiveDismissDisabled(
            keyboardDismissDragInProgress || isTotalFocused || servingContext != nil || showingIngredientPicker
        )
    }

    private var totalsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Logged Recipe")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)

            HStack(spacing: 0) {
                macroCell(value: "\(totalCalories)", label: "Calories")
                Divider().frame(height: 32)
                macroCell(value: "\(totalNutrients["g_protein"] ?? 0)g", label: "Protein")
                Divider().frame(height: 32)
                macroCell(value: "\(totalNutrients["g_carbs"] ?? 0)g", label: "Carbs")
                Divider().frame(height: 32)
                macroCell(value: "\(totalNutrients["g_fat"] ?? 0)g", label: "Fat")
            }
            .padding(.vertical, 6)

            Divider()
                .overlay(textSecondary.opacity(0.10))

            if recipeBaseTotal != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Serving Size")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(textSecondary)

                    measurementServingField(placeholder: totalPlaceholder)
                }
            } else if !ingredients.isEmpty {
                quantityServingControl
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Meal Group")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textSecondary)

                Picker("Meal Group", selection: $mealGroup) {
                    ForEach(MealGroup.allCases) { group in
                        Text(group.title).tag(group)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .padding(18)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    private var ingredientsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Ingredients")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(textPrimary)
                Spacer()
                Text("Tap to adjust · swipe to delete")
                    .font(.caption)
                    .foregroundStyle(textSecondary)
            }
            .padding(18)
            .padding(.bottom, 4)

            Divider()
                .overlay(textSecondary.opacity(0.10))
                .padding(.horizontal, 18)

            List {
                ForEach(Array(ingredients.enumerated()), id: \.element.id) { index, ing in
                    ingredientRow(ing)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(index == ingredients.count - 1 ? .hidden : .visible, edges: .bottom)
                        .listRowSeparatorTint(textSecondary.opacity(0.08))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                removeIngredient(id: ing.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(height: CGFloat(ingredients.count) * 64)

            Button {
                showingIngredientPicker = true
                Haptics.selection()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("Add Ingredient")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    private func removeIngredient(id: UUID) {
        withAnimation { ingredients.removeAll { $0.id == id } }
        Haptics.impact(.light)
    }

    private func ingredientRow(_ ing: RecipeIngredient) -> some View {
        VStack(spacing: 0) {
            Button {
                let food = QuickAddFood(
                    id: ing.sourceQuickAddID ?? ing.id,
                    name: ing.name,
                    calories: ing.baseCalories,
                    nutrientValues: ing.baseNutrients,
                    servingAmount: ing.baseServingAmount,
                    servingUnit: ing.servingUnit,
                    createdAt: Date()
                )
                servingContext = LogServingContext(food: food, ingredientID: ing.id)
                Haptics.selection()
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    FoodLogIconView(
                        token: FoodIconMLMapper.icon(for: ing.name),
                        accent: accent,
                        size: 28
                    )
                    .frame(width: 36, height: 36)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(ing.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(textPrimary)
                            .lineLimit(1)
                        Text("\(servingLabel(amount: ing.loggedServingAmount, unit: ing.servingUnit)) · \(ing.loggedCalories) cal")
                            .font(.caption)
                            .foregroundStyle(textSecondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.4))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func measurementServingField(placeholder: String) -> some View {
        TextField(placeholder, text: $logTotalText)
            .keyboardType(.decimalPad)
            .focused($isTotalFocused)
            .font(.system(size: 18, weight: .regular))
            .padding(.trailing, 52)
            .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
            .overlay(alignment: .trailing) {
                Text(displayedLogMeasurementUnit)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(textSecondary)
                    .padding(.trailing, 14)
                    .allowsHitTesting(false)
            }
    }

    private var quantityServingControl: some View {
        let quantity = max(quantityAmount, 0.25)
        let unit = inflectCountUnitToken(displayedLogMeasurementUnit, quantity: quantity)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Quantity")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)

            HStack(spacing: 18) {
                Button {
                    setQuantity(nextDecrementCount(from: quantity))
                    Haptics.selection()
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title2)
                }
                .foregroundStyle(quantity > 0.25 ? accent : textSecondary.opacity(0.5))
                .disabled(quantity <= 0.25)

                TextField(formatServingSelectorAmount(customServingAmount), text: $logTotalText)
                    .font(.title3.weight(.semibold))
                    .keyboardType(.decimalPad)
                    .focused($isTotalFocused)
                    .multilineTextAlignment(.leading)
                    .frame(width: 118)
                    .padding(.leading, 10)
                    .padding(.vertical, 6)
                    .padding(.trailing, 68)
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
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .padding(.trailing, 10)
                            .allowsHitTesting(false)
                    }

                Button {
                    setQuantity(nextIncrementCount(from: quantity))
                    Haptics.selection()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                }
                .foregroundStyle(accent)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func applyTotalScale() {
        let baseValue = recipeBaseTotal?.value ?? max(recipe.servingAmount, 0.01)
        guard baseValue > 0 else { return }
        let normalized = logTotalText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let entered = Double(normalized), entered > 0 else { return }

        let enteredInBaseUnit: Double
        if let base = recipeBaseTotal, base.isWeight {
            enteredInBaseUnit = normalizedRecipeMeasurement(amount: entered, unit: recipe.servingUnit)?.value
                ?? (logTotalUnit == .ounces ? entered * 28.3495 : entered)
            customServingAmount = entered
            customServingUnit = recipe.servingUnit
        } else if recipeBaseTotal != nil {
            enteredInBaseUnit = normalizedRecipeMeasurement(amount: entered, unit: recipe.servingUnit)?.value ?? entered
            customServingAmount = entered
            customServingUnit = recipe.servingUnit
        } else {
            enteredInBaseUnit = entered
            customServingAmount = entered
            customServingUnit = recipe.servingUnit
        }

        let scale = enteredInBaseUnit / baseValue
        suppressIngredientTotalSync = true
        for i in 0..<ingredients.count {
            let storedMultiplier = recipe.ingredients.first(where: { $0.id == ingredients[i].id })?.logMultiplier ?? 1.0
            ingredients[i].logMultiplier = max(0.01, storedMultiplier * scale)
        }
        DispatchQueue.main.async {
            suppressIngredientTotalSync = false
        }
    }

    private func resetToOriginalServingSize() {
        suppressIngredientTotalSync = true
        ingredients = recipe.ingredients
        customServingAmount = recipe.servingAmount
        customServingUnit = recipe.servingUnit
        DispatchQueue.main.async {
            suppressIngredientTotalSync = false
        }
    }

    private func syncTotalFromIngredients() {
        guard recipeBaseTotal != nil else { return }
        suppressTotalTextScale = true
        customServingAmount = recipe.servingAmount
        logTotalText = formatServingSelectorAmount(recipe.servingAmount)
        DispatchQueue.main.async {
            suppressTotalTextScale = false
        }
    }

    private func setQuantity(_ quantity: Double) {
        let clamped = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        customServingAmount = clamped
        logTotalText = formatServingSelectorAmount(clamped)
    }

    private func nextDecrementCount(from quantity: Double) -> Double {
        let n = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        if n <= 0.25 { return 0.25 }
        if n <= 1 { return max(0.25, n - 0.25) }
        return max(1, n.rounded(.down) - (abs(n.rounded(.down) - n) < 0.001 ? 1 : 0))
    }

    private func nextIncrementCount(from quantity: Double) -> Double {
        let n = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        if n < 1 { return n + 0.25 }
        return min(99, n.rounded(.up) + (abs(n.rounded(.up) - n) < 0.001 ? 1 : 0))
    }

    private func saveAdjustedEntry() {
        let recipeToSave = adjustedRecipe
        let updatedEntry = MealEntry(
            id: entry.id,
            name: recipeToSave.name,
            calories: totalCalories,
            nutrientValues: totalNutrients,
            loggedCount: loggedCountForSavedRecipe(recipeToSave),
            servingAmount: recipeToSave.servingAmount,
            servingUnit: recipeToSave.servingUnit,
            loggedRecipe: recipeToSave,
            createdAt: entry.createdAt,
            mealGroup: mealGroup
        )
        Haptics.notification(.success)
        onSave(updatedEntry)
        dismiss()
    }

    private func loggedCountForSavedRecipe(_ recipe: Recipe) -> Int? {
        guard normalizedRecipeMeasurement(amount: recipe.servingAmount, unit: recipe.servingUnit) == nil else {
            return nil
        }
        let rounded = Int(recipe.servingAmount.rounded())
        guard rounded > 1, abs(recipe.servingAmount - Double(rounded)) <= 0.05 else {
            return nil
        }
        return rounded
    }

    private func macroCell(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(textPrimary)
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func servingLabel(amount: Double, unit: String) -> String {
        let displayUnit = ["g", "gram", "grams", "grms"].contains(unit.lowercased()) ? "g" : unit
        let inflected = inflectServingUnitToken(displayUnit, quantity: amount)
        return "\(formatServingSelectorAmount(amount)) \(inflected)"
    }

    private func displayedMeasurementUnit(for unit: String) -> String {
        guard let measurement = normalizedRecipeMeasurement(amount: 1, unit: unit) else {
            return unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "serving" : unit
        }

        let normalizedUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if measurement.isWeight {
            if ["mg", "milligram", "milligrams"].contains(normalizedUnit) { return "mg" }
            if ["kg", "kilogram", "kilograms"].contains(normalizedUnit) { return "kg" }
            if ["lb", "lbs", "pound", "pounds"].contains(normalizedUnit) { return "lb" }
            return ["oz", "ounce", "ounces"].contains(normalizedUnit) ? "oz" : "g"
        }
        if ["l", "liter", "liters", "litre", "litres"].contains(normalizedUnit) { return "L" }
        if ["cup", "cups"].contains(normalizedUnit) { return "cups" }
        if ["tbsp", "tablespoon", "tablespoons"].contains(normalizedUnit) { return "tbsp" }
        if ["tsp", "teaspoon", "teaspoons"].contains(normalizedUnit) { return "tsp" }
        if ["fl oz", "floz", "fluid ounce", "fluid ounces"].contains(normalizedUnit) { return "fl oz" }
        return "ml"
    }
}
