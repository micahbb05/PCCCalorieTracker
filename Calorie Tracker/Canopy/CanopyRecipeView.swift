import SwiftUI

/// Builds, edits, logs and corrects recipes.
struct CanopyRecipeView: View {
    enum Mode {
        case edit(Recipe?)
        /// Log it with changes that leave the saved recipe alone.
        case log(Recipe)
        case entry(MealEntry, Recipe)
    }

    let mode: Mode
    let nutrients: [NutrientDefinition]
    let sources: CanopyFoodSources
    let onDone: (Recipe, MealGroup) -> Void
    var onDelete: (() -> Void)?
    /// Opens the saved recipe to change it for good.
    var onEditSaved: (() -> Void)?

    @State private var recipe: Recipe
    @State private var name: String
    @State private var meal: MealGroup
    /// What it makes follows the ingredients until it's set by hand.
    @State private var isServingAutomatic: Bool
    @State private var showsServing = false
    @State private var isZeroTyped = false
    @State private var isAdding = false
    @State private var replacing: RecipeIngredient?
    @State private var shareItem: ShareImage?
    @Environment(\.dismiss) private var dismiss
    /// Without this recipe.
    @Environment(\.canopyCaloriesLeft) private var caloriesLeft

    private struct ShareImage: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    init(
        mode: Mode,
        meal: MealGroup,
        nutrients: [NutrientDefinition],
        sources: CanopyFoodSources,
        onDelete: (() -> Void)? = nil,
        onEditSaved: (() -> Void)? = nil,
        onDone: @escaping (Recipe, MealGroup) -> Void
    ) {
        self.mode = mode
        self.nutrients = nutrients
        self.sources = sources
        self.onDelete = onDelete
        self.onEditSaved = onEditSaved
        self.onDone = onDone
        let start: Recipe? = switch mode {
        case let .edit(recipe): recipe
        case let .log(recipe): recipe
        case let .entry(_, recipe): recipe
        }
        let recipe = start ?? Recipe(name: "")
        _recipe = State(initialValue: recipe)
        // A logged part of a recipe can be "1 serving" by choice, so there only a matching weight counts.
        let isEditing = if case .edit = mode { true } else { false }
        _isServingAutomatic = State(initialValue: recipe.hasAutomaticServing && (isEditing || recipe.ingredientWeight != nil))
        _name = State(initialValue: start?.name ?? "")
        if case let .entry(entry, _) = mode { _meal = State(initialValue: entry.mealGroup) } else { _meal = State(initialValue: meal) }
    }

    private var isEditing: Bool { if case .edit = mode { true } else { false } }

    private var title: String {
        switch mode {
        case .edit(nil): "New recipe"
        case .edit: "Edit recipe"
        case .log: "Recipe"
        case .entry: "Edit entry"
        }
    }

    private var actionTitle: String {
        switch mode {
        case .edit(nil): "Save recipe"
        case .edit, .entry: "Save"
        case .log: "Log \(recipe.totalCalories.formatted()) cal to \(meal.title.lowercased())"
        }
    }

    var body: some View {
        CanopyScreen(title: title, collapsedSubtitle: "\(recipe.totalCalories.formatted()) cal") {
            CanopyFoodHeader(calories: recipe.totalCalories, values: recipe.totalNutrients, nutrients: nutrients)
        } rows: {
            if isEditing {
                TextField("Recipe name", text: $name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Canopy.ink)
                    .submitLabel(.done)
            } else {
                CanopyStackingRow(spacing: 12) {
                    Text(name).font(.title3.weight(.semibold)).foregroundStyle(Canopy.ink)
                    CanopyRowSpacer(minLength: 0)
                    CanopyServingButton(
                        name: name,
                        amount: recipe.servingAmount,
                        unit: recipe.servingUnit,
                        caloriesPerUnit: Double(recipe.totalCalories) / recipe.servingAmount
                    ) { new in
                        // What was eaten of the whole recipe, so every ingredient follows it.
                        withAnimation(.snappy) { recipe = recipe.scaled(by: new / recipe.servingAmount) }
                    }
                    .layoutPriority(1)
                }
            }

            CanopySectionTitle(title: "Ingredients", detail: recipe.ingredients.isEmpty ? nil : "\(recipe.ingredients.count)")
            ForEach($recipe.ingredients) { $ingredient in
                ingredientRow($ingredient)
            }
            .onMove { recipe.ingredients.move(fromOffsets: $0, toOffset: $1) }
            Button { isAdding = true } label: {
                CanopyRow("Add ingredients", symbol: "magnifyingglass", showsChevron: true)
            }
            .canopyTap(.plain)

            if isEditing {
                servingRows
            } else {
                CanopySectionTitle(title: "Meal")
                CanopyMealPicker(meal: $meal).listRowSeparator(.hidden)
            }

            if nutrients.count > 3 {
                CanopySectionTitle(title: "Other nutrients")
                ForEach(nutrients.dropFirst(3)) { nutrient in
                    LabeledContent(nutrient.name, value: "\(recipe.totalNutrients[nutrient.key] ?? 0) \(nutrient.unit)")
                        .monospacedDigit()
                }
            }
            if let onDelete {
                Button(isEditing ? "Delete recipe" : "Delete", systemImage: "trash", role: .destructive) {
                    onDelete()
                    dismiss()
                }
                .buttonStyle(.borderless)
                .tint(.red)
                .foregroundStyle(.red)
                .padding(.top, 8)
            }
        }
        .animation(.snappy, value: recipe.ingredients.map(\.id))
        .onChange(of: recipe.ingredients) {
            guard isServingAutomatic, isEditing || recipe.ingredientWeight != nil else { return }
            recipe.useAutomaticServing()
        }
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: actionTitle) {
                onDone(finished, meal)
                dismiss()
            }
            .disabled(isZeroTyped || recipe.ingredients.isEmpty || (isEditing && name.trimmingCharacters(in: .whitespaces).isEmpty))
        }
        .toolbar {
            if let onEditSaved {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit saved recipe", systemImage: "pencil") { Haptics.impact(.light); onEditSaved() }
                }
            }
            if !recipe.ingredients.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Share", systemImage: "square.and.arrow.up") { Haptics.impact(.light); share() }
                }
            }
        }
        .environment(\.canopyCaloriesLeft, caloriesLeft.map { $0 - recipe.totalCalories })
        .sheet(isPresented: $isAdding) {
            CanopySheet {
                CanopyFoodPicker(title: "Add ingredients", purpose: .ingredients { portions in
                    recipe.ingredients += portions.map { RecipeIngredient($0) }
                }, nutrients: nutrients, sources: sources)
            }
            .environment(\.canopyCaloriesLeft, nil)
        }
        .sheet(item: $replacing) { old in
            CanopySheet {
                CanopyFoodPicker(title: "Swap \(old.name)", purpose: .swap { new in
                    recipe.swapIngredient(old.id, for: new)
                }, nutrients: nutrients, sources: sources)
            }
            .environment(\.canopyCaloriesLeft, nil)
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [RecipeImageItemSource(image: item.image, title: name)])
                .presentationDetents([.medium, .large])
        }
    }

    /// The recipe with its trimmed name and unit.
    private var finished: Recipe {
        Recipe(
            id: recipe.id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            ingredients: recipe.ingredients,
            servingAmount: recipe.servingAmount,
            servingUnit: recipe.servingUnit,
            createdAt: recipe.createdAt,
            lastUsedAt: recipe.lastUsedAt
        )
    }

    /// What the whole recipe makes, folded away because it's usually right already.
    @ViewBuilder
    private var servingRows: some View {
        Button {
            withAnimation(.snappy) { showsServing.toggle() }
        } label: {
            HStack(spacing: 8) {
                CanopyRow(
                    title: "Makes",
                    subtitle: isServingAutomatic && recipe.ingredientWeight != nil ? "Total ingredient weight" : nil,
                    value: CanopyUnit(recipe.servingUnit).text(recipe.servingAmount)
                )
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(showsServing ? 180 : 0))
                    .accessibilityHidden(true)
            }
        }
        .canopyTap(.plain)
        .accessibilityHint(showsServing ? "Hides the amount" : "Changes how much the recipe makes")
        .padding(.top, 8)
        if showsServing {
            CanopyAmountControl(
                amount: Binding(
                    get: { recipe.servingAmount },
                    set: { new in
                        // The control shows two decimals, and can hand the same amount back rounded.
                        guard abs(new - recipe.servingAmount) > 0.005 else { return }
                        recipe.servingAmount = new
                        isServingAutomatic = false
                    }
                ),
                unit: recipe.servingUnit,
                isZeroTyped: $isZeroTyped
            )
            .listRowSeparator(.hidden)
            LabeledContent("Unit") {
                HStack(spacing: 4) {
                    TextField("serving", text: Binding(get: { recipe.servingUnit }, set: setServingUnit))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                    Menu("Units", systemImage: "chevron.up.chevron.down") {
                        ForEach(["serving", "oz", "g", "cup", "piece"], id: \.self) { unit in
                            Button(unit) {
                                guard unit != recipe.servingUnit else { return }
                                setServingUnit(unit)
                                Haptics.selection()
                            }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .font(.footnote)
                }
            }
            if !isServingAutomatic, recipe.ingredientWeight != nil {
                Button("Use total ingredient weight", systemImage: "arrow.counterclockwise") {
                    Haptics.selection()
                    withAnimation(.snappy) {
                        recipe.useAutomaticServing()
                        isServingAutomatic = true
                    }
                }
                .labelStyle(CanopyWrappingLabel())
                .buttonStyle(.borderless)
                .tint(Canopy.accent)
            }
        }
    }

    private func setServingUnit(_ unit: String) {
        // A text field can write its text back unchanged when it gains or loses focus.
        guard unit != recipe.servingUnit else { return }
        recipe.changeServingUnit(to: unit)
        isServingAutomatic = false
    }

    private func ingredientRow(_ ingredient: Binding<RecipeIngredient>) -> some View {
        let item = ingredient.wrappedValue
        return HStack(spacing: 12) {
            Button { beginSwap(item) } label: {
                CanopySymbol(name: "arrow.left.arrow.right")
                    .frame(width: 38, height: 38)
                    .background(Canopy.fill, in: .circle)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Swap \(item.name)")
            CanopyStackingRow(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).foregroundStyle(Canopy.ink).canopyLineLimit(2)
                    Text("\(item.loggedCalories.formatted()) cal")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Canopy.secondary)
                        .contentTransition(.numericText())
                }
                CanopyRowSpacer(minLength: 0)
                CanopyServingButton(
                    name: item.name,
                    amount: item.loggedServingAmount,
                    unit: item.servingUnit,
                    caloriesPerUnit: Double(item.baseCalories) / item.baseServingAmount,
                    allowsZero: true
                ) { new in
                    withAnimation(.snappy) { ingredient.wrappedValue.logMultiplier = new / item.baseServingAmount }
                }
                .layoutPriority(1)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button("Delete", systemImage: "trash", role: .destructive) { removeIngredient(item) }
                .tint(.red)
            Button("Swap", systemImage: "arrow.left.arrow.right") { beginSwap(item) }.tint(Canopy.accent)
        }
        .contextMenu {
            Button("Swap", systemImage: "arrow.left.arrow.right") { beginSwap(item) }
            Button("Delete", systemImage: "trash", role: .destructive) { removeIngredient(item) }
                .tint(.red)
        }
    }

    private func beginSwap(_ item: RecipeIngredient) {
        replacing = item
        Haptics.impact(.light)
    }

    private func removeIngredient(_ item: RecipeIngredient) {
        recipe.ingredients.removeAll { $0.id == item.id }
        Haptics.removal()
    }

    private func share() {
        let renderer = ImageRenderer(content: RecipeShareCard(recipe: finished, trackedNutrientKeys: nutrients.map(\.key)))
        renderer.scale = 3
        shareItem = renderer.uiImage.map(ShareImage.init)
    }
}

/// The plus tab's search in a sheet: for a recipe's ingredients, or for food logged to a past day.
struct CanopyFoodPicker: View {
    enum Purpose {
        case ingredients(([CanopyPortion]) -> Void)
        case swap((CanopyPortion) -> Void)
        /// Logs the foods, starting from this meal.
        case log(MealGroup, ([CanopyPortion], MealGroup) -> Void)
    }

    let title: String
    let purpose: Purpose
    let nutrients: [NutrientDefinition]
    let sources: CanopyFoodSources

    @State private var library = CanopyFoodLibrary()
    @State private var query = ""
    @State private var picked: [CanopyPortion] = []
    @State private var pickedMeal: MealGroup?
    /// Foods from a barcode or AI, kept at the top of the list.
    @State private var found: [CanopyFood] = []
    @State private var common = CanopyCommonSearch()
    @State private var ai = CanopyAISearch()
    @State private var isTakingPhoto = false
    /// Set when the photo camera should give way to the barcode one.
    @State private var scansNext = false
    @State private var isScanning = false
    @State private var isEnteringManually = false
    @State private var isWorking = false
    @State private var errorText: String?
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss
    /// Without the foods picked here.
    @Environment(\.canopyCaloriesLeft) private var caloriesLeft

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var pickingIngredient: Bool {
        if case .log = purpose { return false }
        return true
    }

    /// Nil when logging, which has its own bar.
    private var buttonTitle: String? {
        switch purpose {
        case .ingredients: "Add \(picked.count) \(picked.count == 1 ? "ingredient" : "ingredients")"
        case .swap: "Swap"
        case .log: nil
        }
    }

    private var meal: MealGroup {
        if let pickedMeal { return pickedMeal }
        if case let .log(meal, _) = purpose { return meal }
        return .snack
    }

    private func finish() {
        switch purpose {
        case let .ingredients(onPick): onPick(picked)
        case let .swap(onPick): if let first = picked.first { onPick(first) }
        case let .log(_, onLog): onLog(picked, meal)
        }
        dismiss()
    }

    var body: some View {
        CanopyScreen(title: title, showsHeader: false) {
            EmptyView()
        } rows: {
            if isWorking {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Working out the nutrition…").foregroundStyle(Canopy.secondary)
                }
                .listRowSeparator(.hidden)
            }
            if let errorText {
                Text(errorText).font(.subheadline).foregroundStyle(.red).listRowSeparator(.hidden)
            }
            if !found.isEmpty {
                CanopySectionTitle(title: "Just found")
                ForEach(found) { CanopyPickRow(food: $0, picked: $picked, allowsZero: pickingIngredient) }
            }
            if trimmedQuery.isEmpty {
                CanopySectionTitle(title: "Your foods")
                ForEach(library.foods.prefix(40)) { CanopyPickRow(food: $0, picked: $picked, allowsZero: pickingIngredient) }
            } else {
                CanopySearchResults(query: trimmedQuery, library: library, common: common, ai: ai, picked: $picked, allowsZero: pickingIngredient, onAskAI: askAI) { _ in EmptyView() }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            CanopySearchBar(
                text: $query,
                isTyping: $isTyping,
                onSubmit: askAI,
                onBarcode: { isScanning = true },
                onPhoto: {
                    CanopyCamera.shared.warmUp()
                    isTakingPhoto = true
                }
            )
        }
        .safeAreaBar(edge: .bottom) {
            if let buttonTitle, !picked.isEmpty, !isTyping {
                CanopyMainButton(title: buttonTitle, action: finish)
            }
        }
        .canopyLogTray(picked: $picked, meal: Binding(get: { meal }, set: { pickedMeal = $0 }), isEnabled: buttonTitle == nil, onLog: finish)
        .environment(\.canopyCaloriesLeft, caloriesLeft.map { $0 - picked.reduce(0) { $0 + $1.calories } })
        .animation(.snappy, value: picked.isEmpty)
        .onChange(of: picked.map(\.id)) { _, ids in
            if case .swap = purpose, ids.count > 1 { picked.removeFirst(ids.count - 1) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Enter manually", systemImage: "square.and.pencil") { Haptics.impact(.light); isEnteringManually = true }
            }
        }
        .sheet(isPresented: $isEnteringManually) {
            CanopySheet {
                CanopyFoodEditor(
                    title: "Enter manually",
                    portion: CanopyPortion(CanopyFood(name: "", calories: 0, nutrients: [:], servingAmount: 1, servingUnit: "serving", origin: .estimate)),
                    meal: nil,
                    action: .update,
                    nutrients: nutrients,
                    amountScales: false
                ) { portion, _ in
                    var portion = portion
                    if portion.food.name.trimmingCharacters(in: .whitespaces).isEmpty {
                        portion.food.name = buttonTitle == nil ? "Manual Entry" : "Ingredient"
                    }
                    portion.food.usualAmount = portion.amount
                    withAnimation(.snappy) {
                        found.insert(portion.food, at: 0)
                        picked.append(portion)
                    }
                }
            }
        }
        .task { library = sources.library() }
        .task(id: trimmedQuery) { await common.search(trimmedQuery) }
        .onChange(of: trimmedQuery) { _, text in ai.textChanged(to: text) }
        .fullScreenCover(isPresented: $isTakingPhoto, onDismiss: {
            if scansNext { isScanning = true }
            scansNext = false
        }) {
            CanopyPhotoScreen(
                takesNote: false,
                onBarcode: { scansNext = true; isTakingPhoto = false },
                onCancel: { isTakingPhoto = false }
            ) { photos, _ in
                isTakingPhoto = false
                estimate { try await sources.estimatePhotos(photos) }
            }
        }
        .fullScreenCover(isPresented: $isScanning) {
            CanopySheet {
                CanopyBarcodeScreen(isLookingUp: false, didScan: isWorking) { code in
                    guard isScanning, !isWorking else { return }
                    isScanning = false
                    estimate { [CanopyPortion(try await sources.lookUpBarcode(code))] }
                }
            }
        }
    }

    private func askAI() {
        guard !trimmedQuery.isEmpty else { return }
        isTyping = false
        withAnimation(.snappy) { ai.ask(trimmedQuery, with: sources.estimateText) }
    }

    private func estimate(_ work: @escaping () async throws -> [CanopyPortion]) {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        Task {
            do {
                let portions = try await work()
                withAnimation(.snappy) {
                    found = portions.map(\.food) + found
                    picked += portions
                }
                if portions.isEmpty { errorText = "No food was found." }
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            isWorking = false
        }
    }
}
