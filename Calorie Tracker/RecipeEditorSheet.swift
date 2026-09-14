// Calorie Tracker 2026

import SwiftUI

// MARK: - ServingContext

private struct ServingContext: Identifiable {
    let id = UUID()
    var food: QuickAddFood
    let existingIngredientID: UUID?
}

// MARK: - RecipeEditorSheet

struct RecipeEditorSheet: View {
    let existingRecipe: Recipe?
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
    let onSave: (Recipe) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var recipeName: String
    @State private var ingredients: [RecipeIngredient]
    @State private var servingContext: ServingContext?
    @State private var showingIngredientPicker = false
    @State private var swappingIngredientID: UUID?
    @State private var customServingUnit = "serving"
    @State private var customServingAmount: Double
    @State private var customServingAmountText: String
    @State private var servingAmountWasEdited = false
    @State private var suppressServingAmountEdit = false
    @State private var keyboardDismissDragInProgress = false
    @FocusState private var nameFocused: Bool
    @FocusState private var isTotalFocused: Bool
    @FocusState private var isServingUnitFocused: Bool

    init(
        recipe: Recipe?,
        quickAddFoods: [QuickAddFood],
        loggedEntries: [MealEntry] = [],
        trackedNutrientKeys: [String],
        surfacePrimary: Color,
        surfaceSecondary: Color,
        textPrimary: Color,
        textSecondary: Color,
        accent: Color,
        onSearchFoods: @escaping (String) async throws -> [QuickAddFood] = { _ in [] },
        onLookupBarcode: @escaping (String) async throws -> QuickAddFood = { _ in throw URLError(.badURL) },
        onSave: @escaping (Recipe) -> Void
    ) {
        self.existingRecipe = recipe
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
        self.onSave = onSave
        _recipeName = State(initialValue: recipe?.name ?? "")
        _ingredients = State(initialValue: recipe?.ingredients ?? [])
        _customServingAmount = State(initialValue: recipe?.servingAmount ?? 1.0)
        _customServingAmountText = State(initialValue: formatServingSelectorAmount(recipe?.servingAmount ?? 1.0))
        _customServingUnit = State(initialValue: recipe?.servingUnit ?? "serving")
        _servingAmountWasEdited = State(initialValue: recipe != nil)
    }

    private var isValid: Bool {
        !recipeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !ingredients.isEmpty
    }

    private var totalCalories: Int {
        ingredients.reduce(0) { $0 + $1.loggedCalories }
    }

    private var allTotalNutrients: [String: Int] {
        var result: [String: Int] = [:]
        for ing in ingredients {
            for (k, v) in ing.loggedNutrients { result[k, default: 0] += v }
        }
        return result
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
                        nameCard
                        ingredientsCard
                        if !ingredients.isEmpty { totalsCard }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(existingRecipe == nil ? "New Recipe" : "Edit Recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(existingRecipe == nil ? "Save" : "Update") { saveRecipe() }
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(isValid ? accent : textSecondary)
                        .disabled(!isValid)
                }
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard value.translation.height > 8 else { return }
                    guard nameFocused || isTotalFocused || isServingUnitFocused else { return }
                    keyboardDismissDragInProgress = true
                    nameFocused = false
                    isTotalFocused = false
                    isServingUnitFocused = false
                }
                .onEnded { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        keyboardDismissDragInProgress = false
                    }
                }
        )
        .interactiveDismissDisabled(true)
        .onChange(of: customServingAmountText) { _, text in
            guard !suppressServingAmountEdit else { return }
            let norm = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            guard let entered = Double(norm), entered > 0 else { return }
            servingAmountWasEdited = true
            customServingAmount = entered
        }
        .onChange(of: customServingUnit) { _, _ in
            guard !suppressServingAmountEdit else { return }
            servingAmountWasEdited = true
        }
        .onAppear {
            syncMeasuredServingDefaultIfNeeded()
        }
        .onChange(of: ingredients) { _, _ in
            syncMeasuredServingDefaultIfNeeded()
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
                    ingredients.append(ingredient)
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
                        var replacement = ingredient
                        // keep same id slot so position is preserved
                        ingredients[idx] = RecipeIngredient(
                            id: id,
                            sourceQuickAddID: replacement.sourceQuickAddID,
                            name: replacement.name,
                            baseCalories: replacement.baseCalories,
                            baseNutrients: replacement.baseNutrients,
                            baseServingAmount: replacement.baseServingAmount,
                            servingUnit: replacement.servingUnit,
                            logMultiplier: replacement.logMultiplier
                        )
                    }
                    swappingIngredientID = nil
                }
            )
        }
        // Serving sheet for tapping an ingredient
        .sheet(item: $servingContext) { ctx in
            QuickAddServingSheetView(
                item: ctx.food,
                initialBaseline: nil,
                initialSlider: nil,
                initialMultiplier: {
                    if let id = ctx.existingIngredientID,
                       let ing = ingredients.first(where: { $0.id == id }) {
                        return ing.logMultiplier
                    }
                    return 1.0
                }(),
                allowsEditing: false,
                renamedFoodName: Binding(
                    get: { servingContext?.food.name ?? "" },
                    set: { servingContext?.food.name = $0 }
                ),
                confirmButtonTitle: ctx.existingIngredientID == nil ? "Add to Recipe" : "Set Serving Size",
                allowsZeroServing: ctx.existingIngredientID != nil,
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
                    if let id = ctx.existingIngredientID, effectiveMultiplier <= 0 {
                        // Dialing an ingredient down to 0 removes it from the recipe.
                        withAnimation { ingredients.removeAll { $0.id == id } }
                        servingContext = nil
                        Haptics.impact(.medium)
                        return
                    }
                    if let id = ctx.existingIngredientID,
                       let idx = ingredients.firstIndex(where: { $0.id == id }) {
                        ingredients[idx] = RecipeIngredient(
                            id: id,
                            sourceQuickAddID: quickAddFoods.contains(where: { $0.id == ctx.food.id }) ? ctx.food.id : nil,
                            name: finalName,
                            baseCalories: ctx.food.calories,
                            baseNutrients: ctx.food.nutrientValues,
                            baseServingAmount: baseServingAmount,
                            servingUnit: servingUnit,
                            logMultiplier: effectiveMultiplier
                        )
                    } else {
                        let food = ctx.food
                        let ingredient = RecipeIngredient(
                            sourceQuickAddID: quickAddFoods.contains(where: { $0.id == food.id }) ? food.id : nil,
                            name: finalName,
                            baseCalories: food.calories,
                            baseNutrients: food.nutrientValues,
                            baseServingAmount: baseServingAmount,
                            servingUnit: servingUnit,
                            logMultiplier: effectiveMultiplier
                        )
                        ingredients.append(ingredient)
                    }
                    servingContext = nil
                    Haptics.impact(.medium)
                },
                onEdit: {},
                onSaveToQuickAdd: { _ in },
                onDismiss: { servingContext = nil }
            )
        }
    }

    // MARK: - Name Card

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recipe Name")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
            TextField("e.g. Post-Workout Meal", text: $recipeName)
                .focused($nameFocused)
                .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
        }
        .padding(18)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    // MARK: - Ingredients Card

    private var ingredientsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Ingredients")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(textPrimary)
                Spacer()
                if !ingredients.isEmpty {
                    Text("\(ingredients.count) item\(ingredients.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                }
            }
            .padding(18)
            .padding(.bottom, ingredients.isEmpty ? 0 : 4)

            if !ingredients.isEmpty {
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
                                    ingredients.removeAll { $0.id == ing.id }
                                    Haptics.impact(.light)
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
                .frame(height: CGFloat(ingredients.count) * 61)
            }

            Divider()
                .overlay(textSecondary.opacity(0.10))
                .padding(.horizontal, 18)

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

    private func ingredientRow(_ ing: RecipeIngredient) -> some View {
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
            servingContext = ServingContext(food: food, existingIngredientID: ing.id)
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

                Button {
                    swappingIngredientID = ing.id
                    Haptics.selection()
                } label: {
                    Image(systemName: "arrow.2.squarepath")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.6))
                }
                .buttonStyle(.plain)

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

    // MARK: - Totals Card

    private var totalsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recipe Totals")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)

            HStack(spacing: 0) {
                macroCell(value: "\(totalCalories)", label: "Calories")
                Divider().frame(height: 32)
                macroCell(value: "\(allTotalNutrients["g_protein"] ?? 0)g", label: "Protein")
                Divider().frame(height: 32)
                macroCell(value: "\(allTotalNutrients["g_carbs"] ?? 0)g", label: "Carbs")
                Divider().frame(height: 32)
                macroCell(value: "\(allTotalNutrients["g_fat"] ?? 0)g", label: "Fat")
            }
            .padding(.vertical, 6)

            Divider()
                .overlay(textSecondary.opacity(0.10))

            servingSizeEditor
        }
        .padding(18)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    private var servingSizeEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Serving Size")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)

            HStack(spacing: 10) {
                TextField(formatServingSelectorAmount(customServingAmount), text: $customServingAmountText)
                    .keyboardType(.decimalPad)
                    .focused($isTotalFocused)
                    .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)

                TextField("serving", text: $customServingUnit)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isServingUnitFocused)
                    .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                    .frame(width: 110)
            }

            Text("Used as the base amount when logging")
                .font(.caption)
                .foregroundStyle(textSecondary.opacity(0.5))
        }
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

    // MARK: - Helpers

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

    private func syncMeasuredServingDefaultIfNeeded() {
        guard let total = ingredients.measurementTotal else { return }
        guard !servingAmountWasEdited else { return }

        suppressServingAmountEdit = true
        if total.isWeight {
            customServingUnit = "g"
            customServingAmount = total.value
            customServingAmountText = formatServingSelectorAmount(total.value)
        } else {
            customServingUnit = "ml"
            customServingAmount = total.value
            customServingAmountText = formatServingSelectorAmount(total.value)
        }
        DispatchQueue.main.async {
            suppressServingAmountEdit = false
        }
    }

    private func normalizedMeasurement(amount: Double, unit: String) -> (value: Double, isWeight: Bool)? {
        normalizedRecipeMeasurement(amount: amount, unit: unit)
    }

    func servingLabel(amount: Double, unit: String) -> String {
        let displayUnit = ["g", "gram", "grams", "grms"].contains(unit.lowercased()) ? "g" : unit
        let inflected = inflectServingUnitToken(displayUnit, quantity: amount)
        return "\(formatServingSelectorAmount(amount)) \(inflected)"
    }

    private func saveRecipe() {
        let name = recipeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let saved = Recipe(
            id: existingRecipe?.id ?? UUID(),
            name: name.isEmpty ? "Unnamed Recipe" : name,
            ingredients: ingredients,
            servingAmount: customServingAmount,
            servingUnit: customServingUnit,
            createdAt: existingRecipe?.createdAt ?? now,
            lastUsedAt: existingRecipe?.lastUsedAt ?? now
        )
        onSave(saved)
        Haptics.impact(.medium)
        dismiss()
    }
}

// MARK: - IngredientPickerSheet

struct IngredientPickerSheet: View {
    private struct AIIngredientCandidate: Identifiable {
        let id = UUID()
        let food: QuickAddFood
        let subtitle: String
    }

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
    let swappingIngredientID: UUID?
    let onAdd: (RecipeIngredient) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var usdaResults: [QuickAddFood] = []
    @State private var isSearchingUSDA = false
    @State private var usdaError: String? = nil
    @State private var usdaTask: Task<Void, Never>? = nil
    @State private var configuringFood: QuickAddFood? = nil
    @State private var configuringFoodAllowsRename = false
    @State private var configuringFoodName = ""
    @State private var showingBarcodeScanner = false
    @State private var barcodeIsLoading = false
    @State private var barcodeError: String? = nil
    @State private var showingManual = false
    @State private var aiPickerSource: PlateImagePickerView.Source?
    @State private var showingAITextImport = false
    @State private var aiTextInput = ""
    @State private var isAIImportLoading = false
    @State private var aiImportError: String? = nil
    @State private var aiCandidates: [AIIngredientCandidate] = []
    @State private var showingAISelection = false
    @State private var expandedSectionIDs: Set<String> = []
    @State private var keyboardDismissDragInProgress = false
    @FocusState private var searchFocused: Bool

    private let aiFoodPhotoService = AIFoodPhotoService()
    private let aiTextMealService = AITextMealService()
    @AppStorage("aiPortionMeasurementPreferenceRaw") private var aiPortionMeasurementPreferenceRaw: String = AIPortionMeasurementPreference.preferWeight.rawValue

    private var aiPortionMeasurementPreference: AIPortionMeasurementPreference {
        AIPortionMeasurementPreference(rawValue: aiPortionMeasurementPreferenceRaw) ?? .preferWeight
    }

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool { !trimmedSearch.isEmpty }

    // MARK: - Browse sections

    private var recentFoods: [QuickAddFood] {
        Array(quickAddFoods.sorted { $0.lastUsedAt > $1.lastUsedAt }.prefix(5))
    }

    private var foodsBySection: [QuickAddSectionClassifier.Section: [QuickAddFood]] {
        var grouped: [QuickAddSectionClassifier.Section: [QuickAddFood]] = [:]
        let recentIDs = Set(recentFoods.map { $0.id })
        for food in quickAddFoods where !recentIDs.contains(food.id) {
            let section = QuickAddSectionClassifier.shared.classify(food)
            grouped[section, default: []].append(food)
        }
        return grouped
    }

    // MARK: - Search results

    private var filteredQuickAddFoods: [QuickAddFood] {
        guard !trimmedSearch.isEmpty else { return [] }
        return quickAddFoods.filter { $0.name.localizedCaseInsensitiveContains(trimmedSearch) }
    }

    private var filteredLoggedEntries: [QuickAddFood] {
        guard !trimmedSearch.isEmpty else { return [] }
        let quickAddNames = Set(quickAddFoods.map { $0.name.lowercased() })
        // deduplicate by name, prefer most recent
        var seen = Set<String>()
        var results: [QuickAddFood] = []
        let sorted = loggedEntries
            .filter { $0.name.localizedCaseInsensitiveContains(trimmedSearch) }
            .sorted { $0.createdAt > $1.createdAt }
        for entry in sorted {
            let key = entry.name.lowercased()
            guard !seen.contains(key), !quickAddNames.contains(key) else { continue }
            seen.insert(key)
            results.append(mealEntryToQuickAddFood(entry))
        }
        return results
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

                VStack(spacing: 0) {
                    searchBar
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 8)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            if isSearching {
                                searchContent
                            } else {
                                browseContent
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 40)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle(swappingIngredientID != nil ? "Swap Ingredient" : "Add Ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(accent)
                }
            }
        }
        .onChange(of: searchText) { _, newValue in
            scheduleUSDASearch(newValue)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard value.translation.height > 8 else { return }
                    guard searchFocused else { return }
                    keyboardDismissDragInProgress = true
                    searchFocused = false
                }
                .onEnded { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        keyboardDismissDragInProgress = false
                    }
                }
        )
        .interactiveDismissDisabled(
            keyboardDismissDragInProgress ||
            searchFocused ||
            configuringFood != nil ||
            showingBarcodeScanner ||
            showingManual ||
            aiPickerSource != nil ||
            showingAITextImport ||
            showingAISelection
        )
        .fullScreenCover(item: $aiPickerSource) { source in
            PlateImagePickerView(
                source: source,
                onPicked: { data in
                    aiPickerSource = nil
                    Task { @MainActor in
                        await analyzeAIPhotoImport(data)
                    }
                },
                onCancel: {
                    aiPickerSource = nil
                }
            )
        }
        .sheet(item: $configuringFood) { food in
            QuickAddServingSheetView(
                item: food,
                initialBaseline: nil,
                initialSlider: nil,
                initialMultiplier: 1.0,
                allowsEditing: false,
                renamedFoodName: configuringFoodAllowsRename ? Optional($configuringFoodName) : nil,
                confirmButtonTitle: "Add to Recipe",
                isSavedToQuickAdd: true,
                showsSaveToQuickAdd: false,
                trackedNutrientKeys: trackedNutrientKeys,
                surfacePrimary: surfacePrimary,
                surfaceSecondary: surfaceSecondary,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                accent: accent,
                onConfirm: { effectiveMultiplier, _, _, baseServingAmount, servingUnit in
                    let resolvedName = configuringFoodAllowsRename
                        ? configuringFoodName.trimmingCharacters(in: .whitespacesAndNewlines)
                        : food.name
                    let ingredient = RecipeIngredient(
                        sourceQuickAddID: quickAddFoods.contains(where: { $0.id == food.id }) ? food.id : nil,
                        name: resolvedName.isEmpty ? food.name : resolvedName,
                        baseCalories: food.calories,
                        baseNutrients: food.nutrientValues,
                        baseServingAmount: baseServingAmount,
                        servingUnit: servingUnit,
                        logMultiplier: effectiveMultiplier
                    )
                    onAdd(ingredient)
                    configuringFood = nil
                    configuringFoodAllowsRename = false
                    configuringFoodName = ""
                    Haptics.impact(.medium)
                },
                onEdit: {},
                onSaveToQuickAdd: { _ in },
                onDismiss: {
                    configuringFood = nil
                    configuringFoodAllowsRename = false
                    configuringFoodName = ""
                }
            )
        }
        .sheet(isPresented: $showingBarcodeScanner) {
            barcodeScannerSheet
        }
        .sheet(isPresented: $showingManual) {
            ManualIngredientSheet(
                surfacePrimary: surfacePrimary,
                surfaceSecondary: surfaceSecondary,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                accent: accent,
                onAdd: { ingredient in
                    onAdd(ingredient)
                    showingManual = false
                }
            )
        }
        .sheet(isPresented: $showingAITextImport) {
            aiTextImportSheet
        }
        .sheet(isPresented: $showingAISelection) {
            aiSelectionSheet
        }
    }

    // MARK: - Search Bar

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(textSecondary)
            TextField("Search foods…", text: $searchText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($searchFocused)
                .foregroundStyle(textPrimary)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.18))
    }

    // MARK: - Browse Content

    @ViewBuilder
    private var browseContent: some View {
        // Recent section
        if !recentFoods.isEmpty {
            browsingSection(
                id: "recent",
                title: "Recent",
                subtitle: "\(recentFoods.count) item\(recentFoods.count == 1 ? "" : "s")",
                iconSeed: recentFoods.first?.name ?? "food",
                systemIcon: "clock.fill",
                foods: recentFoods
            )
        }

        // Classifier sections
        ForEach(QuickAddSectionClassifier.Section.allCases, id: \.rawValue) { section in
            let foods = foodsBySection[section] ?? []
            if !foods.isEmpty {
                browsingSection(
                    id: section.rawValue,
                    title: section.title,
                    subtitle: "\(foods.count) item\(foods.count == 1 ? "" : "s")",
                    iconSeed: section.iconSeed,
                    systemIcon: nil,
                    foods: foods
                )
            }
        }

        aiIngredientsCard
    }

    private func browsingSection(
        id: String,
        title: String,
        subtitle: String,
        iconSeed: String,
        systemIcon: String?,
        foods: [QuickAddFood]
    ) -> some View {
        let expanded = isSectionExpandedBinding(for: id)
        return VStack(spacing: 0) {
            Button {
                expanded.wrappedValue.toggle()
                Haptics.selection()
            } label: {
                HStack(spacing: 12) {
                    if let iconName = systemIcon {
                        Image(systemName: iconName)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 36, height: 36)
                    } else {
                        FoodLogIconView(
                            token: FoodIconMLMapper.icon(for: iconSeed),
                            accent: accent,
                            size: 30
                        )
                        .frame(width: 36, height: 36)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text(title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(textPrimary)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(textSecondary)
                    }

                    Spacer()

                    Image(systemName: expanded.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.95))
                }
                .padding(18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded.wrappedValue {
                Divider()
                    .overlay(textSecondary.opacity(0.10))
                    .padding(.horizontal, 18)

                VStack(spacing: 6) {
                    ForEach(foods) { food in
                        foodRow(food)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    private var aiIngredientsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Add Ingredients")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textSecondary)
                Spacer()
                if isAIImportLoading {
                    ProgressView()
                        .scaleEffect(0.75)
                        .tint(textSecondary)
                }
            }
            .padding(.horizontal, 4)

            if let aiImportError {
                Text(aiImportError)
                    .font(.caption)
                    .foregroundStyle(textSecondary)
                    .padding(.horizontal, 4)
            }

            HStack(spacing: 10) {
                aiIngredientButton(
                    icon: "camera.fill",
                    label: "Camera"
                ) {
                    aiImportError = nil
                    aiPickerSource = .camera
                    Haptics.selection()
                }

                aiIngredientButton(
                    icon: "photo.on.rectangle.angled",
                    label: "Library"
                ) {
                    aiImportError = nil
                    aiPickerSource = .photoLibrary
                    Haptics.selection()
                }

                aiIngredientButton(
                    icon: "text.bubble.fill",
                    label: "Describe"
                ) {
                    aiImportError = nil
                    showingAITextImport = true
                    Haptics.selection()
                }
            }
            .disabled(isAIImportLoading)

            ingredientActionRow(
                icon: "barcode.viewfinder",
                title: "Scan Barcode"
            ) {
                barcodeError = nil
                showingBarcodeScanner = true
                Haptics.selection()
            }

            Button {
                showingManual = true
                Haptics.selection()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("Enter Manually")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.55))
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(surfaceSecondary.opacity(0.75))
            )
        }
        .padding(16)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    private func aiIngredientButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(0.12))
                        .frame(width: 44, height: 44)
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accent)
                }
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textPrimary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func ingredientActionRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(textSecondary.opacity(0.55))
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(surfaceSecondary.opacity(0.75))
        )
    }

    private var aiTextImportSheet: some View {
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
                        VStack(alignment: .leading, spacing: 4) {
                            Text("AI Describe Ingredient")
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(textPrimary)
                            Text("Describe an ingredient or paste a nutrition label.")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)
                        }

                        TextEditor(text: $aiTextInput)
                            .frame(minHeight: 140)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(surfaceSecondary.opacity(0.95))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(textSecondary.opacity(0.16), lineWidth: 1)
                            )
                            .foregroundStyle(textPrimary)
                            .scrollContentBackground(.hidden)

                        Button {
                            Task { @MainActor in
                                await analyzeAITextImport()
                            }
                        } label: {
                            if isAIImportLoading {
                                ProgressView()
                                    .tint(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            } else {
                                Text("Analyze Ingredient")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .disabled(isAIImportLoading || aiTextInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if let aiImportError {
                            Text(aiImportError)
                                .font(.caption)
                                .foregroundStyle(textSecondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("AI Ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { showingAITextImport = false }
                        .foregroundStyle(accent)
                }
            }
        }
    }

    private var aiSelectionSheet: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: AppTheme.sheetBackgroundGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(aiCandidates) { candidate in
                            Button {
                                showingAISelection = false
                                aiCandidates = []
                                configureFood(candidate.food, allowsRenaming: true)
                                Haptics.selection()
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    FoodLogIconView(
                                        token: FoodIconMLMapper.icon(for: candidate.food.name),
                                        accent: accent,
                                        size: 28
                                    )
                                    .frame(width: 36, height: 36)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(MealEntry.normalizedName(candidate.food.name))
                                            .font(.headline.weight(.semibold))
                                            .foregroundStyle(textPrimary)
                                        Text("\(candidate.food.calories) cal · \(servingLabel(amount: candidate.food.servingAmount, unit: candidate.food.servingUnit))")
                                            .font(.caption)
                                            .foregroundStyle(textSecondary)
                                        Text(candidate.subtitle)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(accent.opacity(0.9))
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle")
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundStyle(accent.opacity(0.75))
                                }
                                .padding(14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Select AI Result")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        showingAISelection = false
                        aiCandidates = []
                    }
                    .foregroundStyle(accent)
                }
            }
        }
    }

    // MARK: - Search Content

    @ViewBuilder
    private var searchContent: some View {
        // Quick Add results
        if !filteredQuickAddFoods.isEmpty {
            searchSectionBlock(
                title: "Quick Add",
                systemIcon: "bolt.fill",
                foods: filteredQuickAddFoods
            )
        }

        // Previously Logged results
        if !filteredLoggedEntries.isEmpty {
            searchSectionBlock(
                title: "Previously Logged",
                systemIcon: "clock.fill",
                foods: filteredLoggedEntries
            )
        }

        // USDA Foods Database
        searchSectionBlock(
            title: "Foods Database",
            systemIcon: "magnifyingglass",
            foods: usdaResults,
            isLoading: isSearchingUSDA,
            error: usdaError
        )

        // Empty state
        if filteredQuickAddFoods.isEmpty && filteredLoggedEntries.isEmpty && usdaResults.isEmpty && !isSearchingUSDA {
            Text("No results for \"\(trimmedSearch)\"")
                .font(.subheadline)
                .foregroundStyle(textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 20)
        }

        // Manual entry shortcut in search mode
        Button {
            showingManual = true
            Haptics.selection()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(0.12))
                        .frame(width: 36, height: 36)
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                }
                Text("Enter Manually")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(textSecondary.opacity(0.5))
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))

        Button {
            barcodeError = nil
            showingBarcodeScanner = true
            Haptics.selection()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(0.12))
                        .frame(width: 36, height: 36)
                    Image(systemName: "barcode.viewfinder")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                }
                Text("Scan Barcode")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(textSecondary.opacity(0.5))
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    @ViewBuilder
    private func searchSectionBlock(
        title: String,
        systemIcon: String,
        foods: [QuickAddFood],
        isLoading: Bool = false,
        error: String? = nil
    ) -> some View {
        if isLoading || !foods.isEmpty || error != nil {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: systemIcon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(textSecondary)
                    Spacer()
                    if isLoading {
                        ProgressView()
                            .scaleEffect(0.75)
                            .tint(textSecondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 6)

                if let errorMsg = error {
                    Text(errorMsg)
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                } else {
                    VStack(spacing: 6) {
                        ForEach(foods) { food in
                            foodRow(food)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
            .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.12))
        }
    }

    // MARK: - Food Row

    private func foodRow(_ food: QuickAddFood) -> some View {
        Button {
            configureFood(food, allowsRenaming: true)
            Haptics.selection()
        } label: {
            HStack(spacing: 12) {
                FoodLogIconView(
                    token: FoodIconMLMapper.icon(for: food.name),
                    accent: accent,
                    size: 28
                )
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(food.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                        .lineLimit(1)
                    Text("\(food.calories) cal · \(servingLabel(amount: food.servingAmount, unit: food.servingUnit))")
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                }

                Spacer()

                Image(systemName: "plus.circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(accent.opacity(0.7))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Barcode Scanner Sheet

    private var barcodeScannerSheet: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                BarcodeScannerView(
                    onScan: { code in
                        guard !barcodeIsLoading else { return }
                        barcodeIsLoading = true
                        barcodeError = nil
                        Task { @MainActor in
                            do {
                                let food = try await onLookupBarcode(code)
                                barcodeIsLoading = false
                                showingBarcodeScanner = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    configureFood(food, allowsRenaming: true)
                                }
                            } catch {
                                barcodeIsLoading = false
                                barcodeError = error.localizedDescription
                            }
                        }
                    },
                    didScan: barcodeIsLoading
                )
                .ignoresSafeArea()

                if barcodeIsLoading {
                    VStack(spacing: 16) {
                        ProgressView()
                            .scaleEffect(1.4)
                            .tint(.white)
                        Text("Looking up barcode…")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(24)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(.black.opacity(0.65))
                    )
                }

                if let errorMsg = barcodeError {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.yellow)
                        Text(errorMsg)
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white)
                        Button("Try Again") {
                            barcodeError = nil
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.white.opacity(0.2)))
                    }
                    .padding(24)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(.black.opacity(0.72))
                    )
                    .padding(.horizontal, 32)
                }
            }
            .navigationTitle("Scan Barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        barcodeError = nil
                        barcodeIsLoading = false
                        showingBarcodeScanner = false
                    }
                    .foregroundStyle(.white)
                }
            }
        }
    }

    // MARK: - AI Import

    @MainActor
    private func analyzeAIPhotoImport(_ imageData: Data) async {
        guard !isAIImportLoading else { return }
        isAIImportLoading = true
        aiImportError = nil

        do {
            let result = try await aiFoodPhotoService.analyze(
                imageData: imageData,
                portionMeasurementPreference: aiPortionMeasurementPreference
            )
            handleAIIngredientCandidates(aiIngredientCandidates(from: result))
        } catch {
            aiImportError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Haptics.notification(.warning)
        }

        isAIImportLoading = false
    }

    @MainActor
    private func analyzeAITextImport() async {
        guard !isAIImportLoading else { return }
        let prompt = aiTextInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            aiImportError = "Describe an ingredient first."
            Haptics.notification(.warning)
            return
        }

        isAIImportLoading = true
        aiImportError = nil

        do {
            let result = try await aiTextMealService.analyze(
                mealText: prompt,
                portionMeasurementPreference: aiPortionMeasurementPreference
            )
            let candidates = aiIngredientCandidates(from: result)
            handleAIIngredientCandidates(candidates)
            if !candidates.isEmpty {
                showingAITextImport = false
            }
        } catch {
            aiImportError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Haptics.notification(.warning)
        }

        isAIImportLoading = false
    }

    private func aiIngredientCandidates(from result: AITextMealAnalysisResult) -> [AIIngredientCandidate] {
        result.items.map { item in
            var nutrientValues = NutrientCatalog.acceptedImportedNutrientValues(item.nutrients)
            if item.protein > 0, nutrientValues["g_protein"] == nil {
                nutrientValues["g_protein"] = item.protein
            }
            let baseCalories = max(item.calories, nutrientValues["calories"] ?? 0)
            nutrientValues.removeValue(forKey: "calories")
            let servingUnit = normalizedAIImportServingUnit(item.servingUnit)
            let scaledPortion = scaledAIPortion(
                name: item.name,
                baseServingAmount: item.servingAmount,
                servingUnit: servingUnit,
                servingItemsCount: item.servingItemsCount,
                estimatedServings: item.estimatedServings,
                estimatedItemCount: item.estimatedItemCount
            )
            let food = makeAIIngredientFood(
                name: item.name,
                calories: scaledImportedValue(baseCalories, by: scaledPortion.multiplier),
                nutrientValues: scaledImportedNutrients(nutrientValues, by: scaledPortion.multiplier),
                servingAmount: scaledPortion.servingAmount,
                servingUnit: servingUnit
            )
            return AIIngredientCandidate(
                food: food,
                subtitle: item.sourceType == "real" ? "AI text web match" : "AI text estimate"
            )
        }
    }

    private func aiIngredientCandidates(from result: AIFoodPhotoAnalysisResult) -> [AIIngredientCandidate] {
        result.items.map { item in
            var nutrientValues = NutrientCatalog.acceptedImportedNutrientValues(item.nutrients)
            if item.protein > 0, nutrientValues["g_protein"] == nil {
                nutrientValues["g_protein"] = item.protein
            }
            let baseCalories = max(item.calories, nutrientValues["calories"] ?? 0)
            nutrientValues.removeValue(forKey: "calories")
            let labelServing = normalizedNutritionLabelImportServingIfNeeded(
                amount: item.servingAmount,
                unit: item.servingUnit,
                isNutritionLabel: result.mode == .nutritionLabel
            )
            let servingUnit = normalizedAIImportServingUnit(labelServing.unit)
            let scaledPortion = scaledAIPortion(
                name: item.name,
                baseServingAmount: labelServing.amount,
                servingUnit: servingUnit,
                servingItemsCount: item.servingItemsCount,
                estimatedServings: item.estimatedServings,
                estimatedItemCount: item.estimatedItemCount
            )
            let food = makeAIIngredientFood(
                name: item.name,
                calories: scaledImportedValue(baseCalories, by: scaledPortion.multiplier),
                nutrientValues: scaledImportedNutrients(nutrientValues, by: scaledPortion.multiplier),
                servingAmount: scaledPortion.servingAmount,
                servingUnit: servingUnit
            )
            let subtitle: String
            if result.mode == .nutritionLabel {
                subtitle = "AI nutrition label"
            } else {
                subtitle = item.sourceType == .real ? "AI photo web match" : "AI photo estimate"
            }
            return AIIngredientCandidate(food: food, subtitle: subtitle)
        }
    }

    @MainActor
    private func handleAIIngredientCandidates(_ candidates: [AIIngredientCandidate]) {
        guard !candidates.isEmpty else {
            aiImportError = "AI did not return any foods."
            Haptics.notification(.warning)
            return
        }

        if candidates.count == 1, let first = candidates.first {
            configureFood(first.food, allowsRenaming: true)
            Haptics.selection()
            return
        }

        aiCandidates = candidates
        showingAISelection = true
        Haptics.selection()
    }

    private func makeAIIngredientFood(
        name: String,
        calories: Int,
        nutrientValues: [String: Int],
        servingAmount: Double,
        servingUnit: String
    ) -> QuickAddFood {
        let now = Date()
        return QuickAddFood(
            id: UUID(),
            name: name,
            calories: max(calories, 0),
            nutrientValues: nutrientValues,
            servingAmount: max(servingAmount, 0.01),
            servingUnit: servingUnit,
            createdAt: now,
            lastUsedAt: now
        )
    }

    private func configureFood(_ food: QuickAddFood, allowsRenaming: Bool) {
        configuringFoodAllowsRename = allowsRenaming
        configuringFoodName = food.name
        configuringFood = food
    }

    private func scaledImportedValue(_ value: Int, by multiplier: Double) -> Int {
        Int((Double(max(value, 0)) * max(multiplier, 0.01)).rounded())
    }

    private func scaledImportedNutrients(_ nutrients: [String: Int], by multiplier: Double) -> [String: Int] {
        nutrients.reduce(into: [:]) { partialResult, entry in
            partialResult[entry.key] = scaledImportedValue(entry.value, by: multiplier)
        }
    }

    private func scaledAIPortion(
        name: String,
        baseServingAmount: Double,
        servingUnit: String,
        servingItemsCount: Double?,
        estimatedServings: Double,
        estimatedItemCount: Double?
    ) -> (servingAmount: Double, multiplier: Double) {
        let safeBaseServingAmount = max(baseServingAmount, 0.01)
        let safeEstimatedServings = max(min(estimatedServings, 100), 0.01)
        let safeServingItemsCount = (servingItemsCount ?? 0) > 0 ? servingItemsCount : nil
        let safeEstimatedItemCount = (estimatedItemCount ?? 0) > 0 ? estimatedItemCount : nil

        guard isLikelyCountServingUnit(name: name, unit: servingUnit) else {
            return (
                servingAmount: max(safeBaseServingAmount * safeEstimatedServings, 0.01),
                multiplier: safeEstimatedServings
            )
        }

        let baseItemCount = max(safeServingItemsCount ?? safeBaseServingAmount, 0.01)
        let consumedItemCount = max(safeEstimatedItemCount ?? (baseItemCount * safeEstimatedServings), 0.01)
        return (
            servingAmount: consumedItemCount,
            multiplier: max(consumedItemCount / baseItemCount, 0.01)
        )
    }

    private func isLikelyCountServingUnit(name: String, unit: String) -> Bool {
        let normalizedUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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
            "chip", "chips"
        ]
        if countUnits.contains(normalizedUnit) { return true }
        return normalizedName.contains("nugget")
            || normalizedName.contains("quesadilla")
            || normalizedName.contains("sandwich")
            || normalizedName.contains("burger")
            || normalizedName.contains("taco")
            || normalizedName.contains("burrito")
            || normalizedName.contains("wrap")
            || normalizedName.contains("cookie")
            || normalizedName.contains("chips")
            || normalizedName.hasSuffix(" chip")
    }

    private func normalizedAIImportServingUnit(_ servingUnit: String) -> String {
        let normalized = servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty ? "serving" : normalized
    }

    private func normalizedNutritionLabelImportServingIfNeeded(
        amount: Double,
        unit: String,
        isNutritionLabel: Bool
    ) -> (amount: Double, unit: String) {
        let normalizedUnit = normalizedAIImportServingUnit(unit)
        let safeAmount = max(amount, 0.01)
        guard isNutritionLabel else { return (safeAmount, normalizedUnit) }
        let suspiciousHouseholdServing =
            (["cup", "cups"].contains(normalizedUnit) && safeAmount > 4)
            || (["tbsp", "tablespoon", "tablespoons"].contains(normalizedUnit) && safeAmount > 16)
            || (["tsp", "teaspoon", "teaspoons"].contains(normalizedUnit) && safeAmount > 48)
        return suspiciousHouseholdServing ? (1, "serving") : (safeAmount, normalizedUnit)
    }

    // MARK: - Helpers

    private func isSectionExpandedBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { expandedSectionIDs.contains(id) },
            set: { expanded in
                if expanded { expandedSectionIDs.insert(id) }
                else { expandedSectionIDs.remove(id) }
            }
        )
    }

    private func scheduleUSDASearch(_ text: String) {
        usdaTask?.cancel()
        usdaTask = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            usdaResults = []
            usdaError = nil
            isSearchingUSDA = false
            return
        }
        isSearchingUSDA = true
        usdaError = nil
        usdaTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                let results = try await onSearchFoods(trimmed)
                guard !Task.isCancelled else { return }
                usdaResults = results
                isSearchingUSDA = false
            } catch is CancellationError {
                // silently cancelled
            } catch {
                guard !Task.isCancelled else { return }
                isSearchingUSDA = false
                usdaError = "Search failed: \(error.localizedDescription)"
            }
        }
    }

    private func mealEntryToQuickAddFood(_ entry: MealEntry) -> QuickAddFood {
        QuickAddFood(
            id: entry.id,
            name: entry.name,
            calories: entry.calories,
            nutrientValues: entry.nutrientValues,
            servingAmount: entry.servingAmount ?? 1.0,
            servingUnit: entry.servingUnit ?? "serving",
            createdAt: entry.createdAt,
            lastUsedAt: entry.createdAt
        )
    }

    func servingLabel(amount: Double, unit: String) -> String {
        let displayUnit = ["g", "gram", "grams", "grms"].contains(unit.lowercased()) ? "g" : unit
        let inflected = inflectServingUnitToken(displayUnit, quantity: amount)
        return "\(formatServingSelectorAmount(amount)) \(inflected)"
    }
}

// MARK: - ManualIngredientSheet

struct ManualIngredientSheet: View {
    let surfacePrimary: Color
    let surfaceSecondary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onAdd: (RecipeIngredient) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var caloriesText = ""
    @State private var proteinText = ""
    @State private var carbsText = ""
    @State private var fatText = ""
    @State private var servingAmountText = "1"
    @State private var servingUnit = "serving"
    @State private var keyboardDismissDragInProgress = false
    @FocusState private var focusedField: ManualField?

    enum ManualField: Hashable {
        case name, calories, protein, carbs, fat, amount, unit
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (Int(caloriesText) ?? -1) >= 0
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
                    VStack(spacing: 16) {
                        formCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Manual Ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add") { addIngredient() }
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(isValid ? accent : textSecondary)
                        .disabled(!isValid)
                }
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard value.translation.height > 8 else { return }
                    guard focusedField != nil else { return }
                    keyboardDismissDragInProgress = true
                    focusedField = nil
                }
                .onEnded { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        keyboardDismissDragInProgress = false
                    }
                }
        )
        .interactiveDismissDisabled(keyboardDismissDragInProgress || focusedField != nil)
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            labeledField("Name", placeholder: "e.g. Brown Rice", text: $name, field: .name)

            HStack(spacing: 12) {
                labeledField("Calories", placeholder: "0", text: $caloriesText, field: .calories, keyboardType: .numberPad)
                labeledField("Protein (g)", placeholder: "0", text: $proteinText, field: .protein, keyboardType: .numberPad)
            }

            HStack(spacing: 12) {
                labeledField("Carbs (g)", placeholder: "0", text: $carbsText, field: .carbs, keyboardType: .numberPad)
                labeledField("Fat (g)", placeholder: "0", text: $fatText, field: .fat, keyboardType: .numberPad)
            }

            Divider().overlay(textSecondary.opacity(0.12))

            HStack(spacing: 12) {
                labeledField("Serving Amount", placeholder: "1", text: $servingAmountText, field: .amount, keyboardType: .decimalPad)
                labeledField("Unit", placeholder: "serving", text: $servingUnit, field: .unit)
            }
        }
        .padding(18)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    @ViewBuilder
    private func labeledField(
        _ label: String,
        placeholder: String,
        text: Binding<String>,
        field: ManualField,
        keyboardType: UIKeyboardType = .default
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
            TextField(placeholder, text: text)
                .focused($focusedField, equals: field)
                .keyboardType(keyboardType)
                .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
        }
    }

    private func addIngredient() {
        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let calories = Int(caloriesText) ?? 0
        let protein = Int(proteinText) ?? 0
        let carbs = Int(carbsText) ?? 0
        let fat = Int(fatText) ?? 0
        let amount = Double(servingAmountText) ?? 1.0
        let unit = servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "serving" : servingUnit

        var nutrients: [String: Int] = [:]
        if protein > 0 { nutrients["g_protein"] = protein }
        if carbs > 0 { nutrients["g_carbs"] = carbs }
        if fat > 0 { nutrients["g_fat"] = fat }

        let ingredient = RecipeIngredient(
            name: resolvedName,
            baseCalories: calories,
            baseNutrients: nutrients,
            baseServingAmount: max(0.01, amount),
            servingUnit: unit
        )
        onAdd(ingredient)
        Haptics.impact(.medium)
        dismiss()
    }
}
