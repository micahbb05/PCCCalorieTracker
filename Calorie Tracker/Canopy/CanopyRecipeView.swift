import SwiftUI

/// An amount being changed on a recipe's page, before its sheet closes.
/// Only what shows the total reads this, so dragging the ruler doesn't redraw the whole page.
@Observable
final class CanopyRecipeDraft {
    /// Calories for all of it.
    var calories: Double?
    /// How much of the recipe.
    var serving: Double?
    var ingredient: Ingredient?

    struct Ingredient: Equatable {
        let id: UUID
        let amount: Double
    }

    /// The recipe as it would be if the sheet closed now, or nil when nothing is being changed.
    func applied(to recipe: Recipe, exact: Recipe) -> Recipe? {
        if let calories { return exact.reaching(calories: calories).inWholeGrams() }
        if let serving {
            // Opening the sheet changes nothing by itself.
            return abs(serving - recipe.servingAmount) < 0.000001 ? nil : exact.scaled(by: serving / recipe.servingAmount)
        }
        guard let ingredient, let index = recipe.ingredients.firstIndex(where: { $0.id == ingredient.id }) else { return nil }
        var copy = recipe
        copy.ingredients[index].logMultiplier = ingredient.amount / copy.ingredients[index].baseServingAmount
        return copy
    }
}

/// Builds, edits, logs and corrects recipes.
struct CanopyRecipeView: View {
    enum Mode {
        case edit(Recipe?)
        /// Log it with changes that leave the saved recipe alone.
        case log(Recipe)
        case entry(MealEntry, Recipe)
    }

    let mode: Mode
    /// Not among the saved recipes yet: an empty one, or a copy.
    let isNew: Bool
    let nutrients: [NutrientDefinition]
    let sources: CanopyFoodSources
    /// The recipe as saved, when what is logged can also change it.
    var savedRecipe: Recipe?
    /// The saved recipe a logged one came from, which has the steps.
    var howTo: Recipe?
    /// Gives the saved recipe with the same changes too, when it was asked for.
    let onDone: (Recipe, MealGroup, Recipe?) -> Void
    var onDelete: (() -> Void)?
    /// Opens the saved recipe to change it for good.
    var onEditSaved: (() -> Void)?

    @State private var recipe: Recipe
    @State private var name: String
    @State private var meal: MealGroup
    /// As the screen opened, to tell whether anything has changed.
    @State private var originalRecipe: Recipe
    @State private var originalName: String
    @State private var originalMeal: MealGroup
    /// What it makes follows the ingredients until it's set by hand.
    @State private var isServingAutomatic: Bool
    /// How much of the recipe is being logged, so changes can be saved at its full size.
    @State private var portion = 1.0
    /// Ingredients rounded to a weight when the calories were set, with their exact amounts.
    /// Later changes start from those, so nothing drifts, and rounding doesn't count as a change to the recipe.
    @State private var rounded: [UUID: (shown: RecipeIngredient, exact: RecipeIngredient)] = [:]
    @State private var draft = CanopyRecipeDraft()
    @State private var savesChanges = false
    @State private var showsServing = false
    @State private var isZeroTyped = false
    @State private var isAdding = false
    @State private var showsSteps = false
    @State private var replacing: RecipeIngredient?
    /// The ingredient whose numbers are being corrected.
    @State private var correcting: RecipeIngredient?
    @State private var shareItem: ShareImage?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    private struct ShareImage: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    init(
        mode: Mode,
        isNew: Bool = false,
        meal: MealGroup,
        nutrients: [NutrientDefinition],
        sources: CanopyFoodSources,
        savedRecipe: Recipe? = nil,
        howTo: Recipe? = nil,
        onDelete: (() -> Void)? = nil,
        onEditSaved: (() -> Void)? = nil,
        onDone: @escaping (Recipe, MealGroup, Recipe?) -> Void
    ) {
        self.mode = mode
        self.isNew = isNew
        self.nutrients = nutrients
        self.sources = sources
        self.savedRecipe = savedRecipe
        self.howTo = howTo ?? savedRecipe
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
        _originalRecipe = State(initialValue: recipe)
        // A logged part of a recipe can be "1 serving" by choice, so there only a matching weight counts.
        let isEditing = if case .edit = mode { true } else { false }
        _isServingAutomatic = State(initialValue: recipe.hasAutomaticServing && (isEditing || recipe.ingredientWeight != nil))
        _name = State(initialValue: start?.name ?? "")
        _originalName = State(initialValue: start?.name ?? "")
        let startMeal = if case let .entry(entry, _) = mode { entry.mealGroup } else { meal }
        _meal = State(initialValue: startMeal)
        _originalMeal = State(initialValue: startMeal)
    }

    private var isEditing: Bool { if case .edit = mode { true } else { false } }

    private var hasChanges: Bool {
        // A blank name is stored as "Unnamed Recipe", so the name as typed is compared instead.
        // Closing a copy would lose it, even with nothing changed.
        (isNew && !originalRecipe.ingredients.isEmpty)
            || name != originalName
            || recipe.ingredients != originalRecipe.ingredients
            || abs(recipe.servingAmount - originalRecipe.servingAmount) > 0.005
            || recipe.servingUnit != originalRecipe.servingUnit
            || meal != originalMeal
    }

    private var title: String {
        switch mode {
        case .edit where isNew: "New recipe"
        case .edit: "Edit recipe"
        // The name is right under the bar.
        case .log: ""
        case .entry: "Edit entry"
        }
    }

    private var actionTitle: String {
        switch mode {
        case .edit where isNew: "Save recipe"
        case .edit, .entry: "Save"
        case .log: "Log \(recipe.totalCalories.formatted()) cal to \(meal.title.lowercased())"
        }
    }

    private var shortActionTitle: String? {
        if case .log = mode { "Log \(recipe.totalCalories.formatted()) cal" } else { nil }
    }

    /// How many servings the numbers on top are split into. One, unless the recipe says how many it makes.
    private var servings: Double {
        isEditing && CanopyUnit(recipe.servingUnit).label(for: 1) == "serving" ? max(recipe.servingAmount, 1) : 1
    }

    private func perServing(_ amount: Int) -> Int { Int((Double(amount) / servings).rounded()) }

    /// Before any rounding to whole grams.
    private var exactRecipe: Recipe {
        var exact = recipe
        exact.ingredients = recipe.ingredients.map { ingredient in
            if let was = rounded[ingredient.id], was.shown == ingredient { was.exact } else { ingredient }
        }
        return exact
    }

    /// Changes how much of the recipe it is, so every ingredient follows.
    private func setServing(_ amount: Double) {
        let scale = amount / recipe.servingAmount
        withAnimation(.snappy) {
            recipe = exactRecipe.scaled(by: scale)
            rounded = [:]
            portion *= scale
        }
    }

    private func setCalories(_ calories: Double) {
        let exact = exactRecipe
        guard exact.totalCalories > 0 else { return }
        let new = exact.reaching(calories: calories), shown = new.inWholeGrams()
        withAnimation(.snappy) {
            recipe = shown
            rounded = Dictionary(zip(shown.ingredients, new.ingredients).map { ($0.id, ($0, $1)) }, uniquingKeysWith: { first, _ in first })
            portion *= calories / Double(exact.totalCalories)
        }
    }

    private func servingButton(total: CanopyFoodTotal? = nil) -> CanopyServingButton {
        CanopyServingButton(
            name: name,
            amount: recipe.servingAmount,
            unit: recipe.servingUnit,
            caloriesPerUnit: Double(recipe.totalCalories) / recipe.servingAmount,
            look: .quiet,
            total: total,
            onSetCalories: setCalories,
            onDraftCalories: { [draft] in draft.calories = $0 },
            onDraft: { [draft] in draft.serving = $0 },
            onChange: setServing
        )
    }

    private func subtitle(_ recipe: Recipe) -> String {
        "\(perServing(recipe.totalCalories).formatted()) cal\(servings > 1 ? " per serving" : "")"
    }

    var body: some View {
        CanopyScreen(
            title: title, headline: isEditing ? nil : name, collapsedSubtitle: subtitle(recipe),
            liveSubtitle: { draft.applied(to: recipe, exact: exactRecipe).map(subtitle) },
            fadesBehindButton: true
        ) {
            CanopyRecipeHeader(draft: draft, recipe: recipe, exact: exactRecipe) { recipe in
                let calories = perServing(recipe.totalCalories)
                CanopyFoodHeader(
                    calories: calories,
                    caption: servings > 1 ? "calories per serving" : "calories",
                    values: NetCarbs.totals([recipe.totalNutrients]).mapValues(perServing),
                    nutrients: nutrients,
                    changer: isEditing ? nil : servingButton(total: CanopyFoodTotal(calories: calories, isBoxed: true))
                )
            }
        } rows: {
            if isEditing {
                TextField("Recipe name", text: $name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Canopy.ink)
                    .submitLabel(.done)
            } else {
                CanopyStackingRow(spacing: 12) {
                    Text("Amount").font(.headline).foregroundStyle(Canopy.ink)
                    CanopyRowSpacer(minLength: 0)
                    servingButton().layoutPriority(1)
                }
            }

            howToRow

            CanopySectionTitle(title: "Ingredients")
            ForEach($recipe.ingredients) { $ingredient in
                ingredientRow($ingredient)
            }
            .onMove { recipe.ingredients.move(fromOffsets: $0, toOffset: $1) }
            Button { isAdding = true } label: {
                CanopyRow("Add ingredients", symbol: "magnifyingglass", showsChevron: true)
            }
            .canopyTap(.plain)
            if changedSavedRecipe != nil {
                Toggle(isOn: $savesChanges) {
                    Text("Save changes to recipe").foregroundStyle(Canopy.ink)
                }
                .sensoryFeedback(.selection, trigger: savesChanges)
            }

            if isEditing {
                servingRows
            } else {
                CanopyMealRows(meal: $meal)
            }

            if nutrients.count > 3 {
                CanopySectionTitle(title: "Other nutrients")
                ForEach(nutrients.dropFirst(3)) { nutrient in
                    LabeledContent(nutrient.name, value: "\(perServing(recipe.totalNutrients.nutrient(nutrient.key) ?? 0)) \(nutrient.unit)")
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
        .animation(.snappy, value: changedSavedRecipe != nil)
        .onChange(of: recipe.ingredients) {
            guard isServingAutomatic, isEditing || recipe.ingredientWeight != nil else { return }
            recipe.useAutomaticServing()
        }
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: actionTitle, shortTitle: shortActionTitle) {
                onDone(finished, meal, savesChanges ? changedSavedRecipe : nil)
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
        .sheet(isPresented: $showsSteps) {
            CanopySheet(closesWithDone: true) { CanopyRecipeSteps(recipe: cookedRecipe, steps: method.steps ?? [], page: method.page) }
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isAdding) {
            CanopySheet {
                CanopyFoodPicker(title: "Add ingredients", purpose: .ingredients { portions in
                    recipe.ingredients += portions.map { RecipeIngredient($0) }
                }, nutrients: nutrients, sources: sources)
            }
        }
        .canopySheet(item: $replacing) { old in
            CanopySheet {
                CanopyFoodPicker(title: "Swap \(old.name)", purpose: .swap { new in
                    recipe.swapIngredient(old.id, for: new)
                }, nutrients: nutrients, sources: sources) { sources.swaps(old, recipe, $0) }
            }
        }
        .canopySheet(item: $correcting) { item in
            CanopySheet {
                CanopyFoodEditor(
                    title: "Edit ingredient", portion: CanopyPortion(CanopyFood(item)), meal: nil, action: .update, nutrients: nutrients
                ) { portion, _ in
                    guard let index = recipe.ingredients.firstIndex(where: { $0.id == item.id }) else { return }
                    recipe.ingredients[index] = RecipeIngredient(portion, id: item.id)
                }
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [RecipeImageItemSource(image: item.image, title: name)])
                .presentationDetents([.medium, .large])
        }
        .canopyUnsavedChanges(hasChanges)
    }

    /// Whichever has the steps or the page it came from.
    private var method: Recipe { recipe.steps == nil && recipe.link == nil ? howTo ?? recipe : recipe }

    /// All of what the recipe makes, with the swaps made here, whatever amount is being logged.
    private var cookedRecipe: Recipe {
        var whole = recipe
        switch mode {
        case .edit: break
        case .log:
            guard let savedRecipe else { return howTo ?? recipe }
            let part = originalRecipe.servingAmount / savedRecipe.servingAmount * portion
            guard part > 0 else { return savedRecipe }
            whole = exactRecipe.scaled(by: 1 / part)
            whole.servingAmount = savedRecipe.servingAmount
            whole.servingUnit = savedRecipe.servingUnit
        // A logged recipe is what was eaten; the steps make the saved one.
        case .entry: whole = howTo ?? recipe
        }
        whole.name = name
        return whole
    }

    @ViewBuilder
    private var howToRow: some View {
        if let steps = method.steps, !steps.isEmpty {
            Button {
                Haptics.impact(.light)
                showsSteps = true
            } label: {
                CanopyRecipeStepsRow(recipe: cookedRecipe.id, steps: steps)
            }
            .canopyTap(.plain)
        } else if let page = method.page {
            Link(destination: page) { CanopyRow("Open original page", symbol: "safari", showsChevron: true) }
                .canopyTap(.plain)
        }
    }

    /// The saved recipe with the changes made here, or nil when there are none to save.
    private var changedSavedRecipe: Recipe? {
        savedRecipe?.withChanges(from: originalRecipe, to: exactRecipe, portion: portion)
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
            lastUsedAt: recipe.lastUsedAt,
            steps: recipe.steps,
            link: recipe.link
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
        let calories = "\(item.loggedCalories.formatted()) cal"
        return Group {
            if typeSize.isAccessibilitySize {
                largeIngredient(ingredient)
            } else {
                CanopyStackingRow(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Button { beginCorrecting(item) } label: {
                            Text(item.name)
                                .foregroundStyle(Canopy.ink)
                                .multilineTextAlignment(.leading)
                                .canopyLineLimit(2)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(calories)
                        .accessibilityHint("Changes its calories and nutrients")
                        CanopyStackingRow(spacing: 10) {
                            Button { beginCorrecting(item) } label: {
                                Text(calories)
                                    .monospacedDigit()
                                    .foregroundStyle(Canopy.secondary)
                                    .contentTransition(.numericText())
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            // The name's button already says it.
                            .accessibilityHidden(true)
                            swapButton(item)
                        }
                        .font(.subheadline)
                    }
                    CanopyRowSpacer(minLength: 0)
                    ingredientAmount(ingredient)
                    .layoutPriority(1)
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button("Delete", systemImage: "trash", role: .destructive) { removeIngredient(item) }
                .tint(.red)
            Button("Swap", systemImage: "arrow.left.arrow.right") { beginSwap(item) }.tint(Canopy.accent)
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { beginCorrecting(item) }
            Button("Swap", systemImage: "arrow.left.arrow.right") { beginSwap(item) }
            Button("Delete", systemImage: "trash", role: .destructive) { removeIngredient(item) }
                .tint(.red)
        }
    }

    private func ingredientAmount(_ ingredient: Binding<RecipeIngredient>) -> some View {
        let item = ingredient.wrappedValue
        return CanopyServingButton(
            name: item.name,
            amount: item.loggedServingAmount,
            unit: item.servingUnit,
            caloriesPerUnit: Double(item.baseCalories) / item.baseServingAmount,
            allowsZero: true,
            look: .quiet,
            onDraft: { [draft] in draft.ingredient = $0.map { .init(id: item.id, amount: $0) } },
            servingSize: item.baseServingAmount,
            onChangeUnit: { change in
                var portion = CanopyPortion(CanopyFood(item), amount: item.loggedServingAmount)
                portion.changeUnit(change)
                withAnimation(.snappy) { ingredient.wrappedValue = RecipeIngredient(portion, id: item.id) }
            }
        ) { new in
            withAnimation(.snappy) { ingredient.wrappedValue.logMultiplier = new / item.baseServingAmount }
        }
    }

    /// Two lines instead of four: the name with a swap button beside it, then the amount and its calories.
    private func largeIngredient(_ ingredient: Binding<RecipeIngredient>) -> some View {
        let item = ingredient.wrappedValue
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { beginCorrecting(item) } label: {
                    Text(item.name)
                        .fontWeight(.medium)
                        .foregroundStyle(Canopy.ink)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue("\(item.loggedCalories.formatted()) cal")
                .accessibilityHint("Changes its calories and nutrients")
                Button { beginSwap(item) } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Canopy.ink)
                        .frame(width: 52, height: 52)
                        .background(Canopy.fill, in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Swap \(item.name)")
            }
            CanopyFittingRow {
                ingredientAmount(ingredient)
            } trailing: {
                Text("\(item.loggedCalories.formatted()) cal")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Canopy.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func swapButton(_ item: RecipeIngredient) -> some View {
        Button { beginSwap(item) } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.left.arrow.right").font(.caption2.weight(.semibold))
                Text("Swap").font(.footnote.weight(.medium))
            }
            // Not blue, so the amount stands out. The pill sets it apart from the calories.
            .foregroundStyle(Canopy.ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Canopy.fill, in: .capsule)
            // Easier to tap than it looks, mostly downward so it stays off the name.
            .padding(EdgeInsets(top: 8, leading: 6, bottom: 12, trailing: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(EdgeInsets(top: -8, leading: -6, bottom: -12, trailing: -12))
        .accessibilityLabel("Swap \(item.name)")
    }

    private func beginCorrecting(_ item: RecipeIngredient) {
        correcting = item
        Haptics.impact(.light)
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

/// Follows an amount while it is being changed, without redrawing the ingredients.
private struct CanopyRecipeHeader<Content: View>: View {
    let draft: CanopyRecipeDraft
    let recipe: Recipe
    let exact: Recipe
    @ViewBuilder let content: (Recipe) -> Content

    var body: some View { content(draft.applied(to: recipe, exact: exact) ?? recipe) }
}

/// The plus tab's search in a sheet: for a recipe's ingredients, or for food logged to a past day.
struct CanopyFoodPicker: View {
    enum Purpose {
        case ingredients(([CanopyPortion]) -> Void)
        case swap((CanopyPortion) -> Void)
        /// Logs the foods, starting from this meal. A recipe is logged from its own page.
        case log(MealGroup, onLog: ([CanopyPortion], MealGroup) -> Void, onLogRecipe: (Recipe, MealGroup, Recipe?) -> Void, onSaveRecipe: (Recipe) -> Void)
    }

    let title: String
    let purpose: Purpose
    let nutrients: [NutrientDefinition]
    let sources: CanopyFoodSources
    /// Foods to put first when swapping.
    var findSwaps: ((CanopyFoodLibrary) -> CanopySwaps)?

    @State private var library = CanopyFoodLibrary()
    @State private var swaps = CanopySwaps()
    @State private var query = ""
    @State private var picked: [CanopyPortion] = []
    @State private var pickedMeal: MealGroup?
    /// Foods from a barcode or AI, kept at the top of the list.
    @State private var found: [CanopyFood] = []
    @State private var common = CanopyCommonSearch()
    @State private var ai = CanopyAISearch()
    @State private var submittedQuery: String?
    @State private var isTakingPhoto = false
    @State private var asking: CanopyAILock?
    /// Set when the photo camera should give way to the barcode one.
    @State private var scansNext = false
    @State private var isScanning = false
    @Namespace private var cameraZoom
    @State private var isEnteringManually = false
    @State private var openRecipe: Recipe?
    @State private var didLogRecipe = false
    @State private var isWorking = false
    @State private var errorText: String?
    @State private var notice: CanopyAINotice?
    @State private var isTyping = false
    @Environment(\.dismiss) private var dismiss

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
        if case let .log(meal, _, _, _) = purpose { return meal }
        return .snack
    }

    private func finish() {
        switch purpose {
        case let .ingredients(onPick): onPick(picked)
        case let .swap(onPick): if let first = picked.first { onPick(first) }
        case let .log(_, onLog, _, _): onLog(picked, meal)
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
            if common.scope == nil, !found.isEmpty {
                CanopyFoodHeading(title: "Just found", symbol: "sparkles")
                if found.contains(where: \.isEstimatedHere) {
                    CanopyPhoneSourceRow(source: .estimate).canopyCardRow(.middle)
                }
                ForEach(found) { pickRow($0, isLast: $0.id == found.last?.id) }
            }
            if trimmedQuery.isEmpty && common.scope == nil {
                section("Used here before", symbol: "clock", swaps.used)
                section("Suggested swaps", symbol: "arrow.left.arrow.right", swaps.suggested)
                let shown = Set((swaps.used + swaps.suggested).map { CanopySwaps.key($0.name) })
                section("Your foods", symbol: "bookmark", Array(library.foods.lazy.filter { !shown.contains(CanopySwaps.key($0.name)) }.prefix(40)))
            } else {
                CanopySearchResults(query: trimmedQuery, library: library, common: common, ai: ai, picked: $picked, isIngredient: pickingIngredient, onRestaurant: openRestaurant, onAskAI: { askAI() }, onGetPro: askAgain, onOpenRecipe: recipeOpener) { unchangedButton($0) }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            CanopySearchBar(
                text: $query, common: common,
                isTyping: $isTyping,
                onSubmit: submitSearch,
                onBarcode: { isScanning = true },
                onPhoto: {
                    guard !CanopyAIAccess.shared.isLocked else { return asking = .photo }
                    AIConsentQuestion.beforeFood {
                        CanopyCamera.shared.warmUp()
                        isTakingPhoto = true
                    }
                }
            )
            .environment(\.canopyCameraZoom, cameraZoom)
        }
        .safeAreaBar(edge: .bottom) {
            if let buttonTitle, !picked.isEmpty, !isTyping {
                CanopyMainButton(title: buttonTitle, action: finish)
            }
        }
        .canopyLogTray(picked: $picked, meal: Binding(get: { meal }, set: { pickedMeal = $0 }), isEnabled: buttonTitle == nil, onSaveRecipe: savePickedAsRecipe, onLog: finish)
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
        .canopySheet(item: $openRecipe, onDismiss: {
            // Foods already picked are still waiting to be logged.
            if didLogRecipe, picked.isEmpty { dismiss() }
            didLogRecipe = false
        }) { recipe in
            CanopySheet {
                CanopyRecipeView(
                    mode: .log(recipe),
                    meal: meal,
                    nutrients: nutrients,
                    sources: sources,
                    savedRecipe: sources.savedRecipe(recipe)
                ) { recipe, meal, saved in
                    guard case let .log(_, _, onLogRecipe, _) = purpose else { return }
                    onLogRecipe(recipe, meal, saved)
                    didLogRecipe = true
                }
            }
        }
        .canopyUnsavedChanges(!picked.isEmpty)
        .canopySubscribeSheet($asking)
        .canopyAINotice($notice)
        .task {
            let foods = sources.library()
            library = foods
            common.learnBrands(of: foods.foods)
            if let findSwaps { swaps = findSwaps(foods) }
        }
        // Someone with a few free tries gets an estimate while typing, which counts only once it's logged.
        .task(id: trimmedQuery) {
            let text = trimmedQuery
            guard CanopyAIAccess.shared.freeLeft != nil, AIConsent.food.isAllowed, common.scope == nil else { return }
            await common.search(text)
            guard !Task.isCancelled, common.scope == nil else { return }
            await ai.preview(text, library: library, common: common, with: sources.previewDescription)
        }
        .task(id: common.searchID(trimmedQuery)) { await common.search(trimmedQuery) }
        .task(id: submittedQuery) {
            guard let text = submittedQuery, !text.isEmpty, text == trimmedQuery else { return }
            if let restaurant = common.scope {
                await common.search(text)
                guard !Task.isCancelled, common.scope == restaurant, text == trimmedQuery,
                      common.loadedScope == restaurant,
                      common.loadedKey == CanopyCommonSearch.words(in: text).lowercased() else { return }
                submittedQuery = nil
                if common.needsAI(text, library: library.foods) { askAI(byItself: true) }
                return
            }
            await common.prepareRestaurants()
            guard !Task.isCancelled, common.scope == nil, text == trimmedQuery else { return }
            if let filter = common.filter(in: text, submitted: true) {
                submittedQuery = nil
                openRestaurant(filter.brand)
                query = filter.rest
                return
            }
            await common.search(text)
            guard !Task.isCancelled, common.scope == nil, text == trimmedQuery else { return }
            submittedQuery = nil
            if LocalFoodSearch(query: text, library: library.foods, served: [], common: common).needsAI {
                askAI(byItself: true)
            }
        }
        .onChange(of: common.estimateQuery(trimmedQuery)) { _, text in
            submittedQuery = nil
            ai.textChanged(to: text)
        }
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
                estimate(photos)
            }
            .navigationTransition(.zoom(sourceID: CanopyCameraButton.photo, in: cameraZoom))
        }
        .fullScreenCover(isPresented: $isScanning) {
            CanopySheet {
                CanopyBarcodeScreen(isLookingUp: false, didScan: isWorking) { code in
                    guard isScanning, !isWorking else { return }
                    isScanning = false
                    estimate { [CanopyPortion(try await sources.lookUpBarcode(code))] }
                }
            }
            .canopySwipeToClose()
            .navigationTransition(.zoom(sourceID: CanopyCameraButton.barcode, in: cameraZoom))
        }
    }

    @ViewBuilder
    private func section(_ title: String, symbol: String, _ foods: [CanopyFood]) -> some View {
        if !foods.isEmpty {
            CanopyFoodHeading(title: title, symbol: symbol)
            ForEach(foods) { pickRow($0, isLast: $0.id == foods.last?.id) }
        }
    }

    /// Only food being logged opens a recipe's page. An ingredient is added as it is.
    private var recipeOpener: ((Recipe) -> Void)? {
        pickingIngredient ? nil : { openRecipe = $0 }
    }

    private func pickRow(_ food: CanopyFood, isLast: Bool) -> some View {
        CanopyPickRow(food: food, picked: $picked, isIngredient: pickingIngredient, restaurant: common.brand(for: food), onOpenRecipe: recipeOpener, place: isLast ? .last : .middle)
            .contextMenu { unchangedButton(food) }
    }

    /// Skips the recipe's page, for logging it as it is along with other foods.
    @ViewBuilder
    private func unchangedButton(_ food: CanopyFood) -> some View {
        if !pickingIngredient, food.recipe != nil, !picked.contains(where: { $0.id == food.id }) {
            Button("Select without changes", systemImage: "checkmark.circle") {
                withAnimation(.snappy) { picked.append(CanopyPortion(food)) }
                Haptics.selection()
            }
        }
    }

    /// The new recipe takes the place of the foods it was made from, ready to log.
    private func savePickedAsRecipe(_ name: String) {
        guard case let .log(_, _, _, onSaveRecipe) = purpose else { return }
        let recipe = Recipe(name: name, portions: picked)
        onSaveRecipe(recipe)
        Haptics.notification(.success)
        withAnimation(.snappy) {
            library = sources.library()
            common.learnBrands(of: library.foods)
            picked = [CanopyPortion(CanopyFood(recipe))]
            common.scope = nil
            query = ""
        }
    }

    private func openRestaurant(_ restaurant: String) {
        submittedQuery = nil
        common.scope = restaurant
        query = ""
        isTyping = true
    }

    private func submitSearch() {
        // Keep the keyboard open when Search turns a restaurant into a filter.
        if common.scope == nil, let filter = common.filter(in: trimmedQuery, submitted: true) {
            openRestaurant(filter.brand)
            query = filter.rest
            return
        }
        isTyping = false
        submittedQuery = trimmedQuery.isEmpty ? nil : trimmedQuery
    }

    /// `byItself` when Search asks without being told to. It never brings up the question about Google's AI;
    /// the Ask AI button does.
    private func askAI(byItself: Bool = false) {
        guard !trimmedQuery.isEmpty else { return }
        let access = CanopyAIAccess.shared
        // Search doesn't spend someone's few free tries.
        if byItself, !access.runsByItself { return }
        guard !access.isLocked else { return asking = .typed }
        guard !AIConsent.food.isAllowed else { return startAI() }
        let text = trimmedQuery
        Task {
            let isAllowed = byItself ? await access.runsHere() : await AIConsentQuestion.allowsFood()
            if isAllowed, text == trimmedQuery { startAI() }
        }
    }

    private func startAI() {
        guard !trimmedQuery.isEmpty else { return }
        isTyping = false
        guard !CanopyAIAccess.shared.isLocked else { return asking = .typed }
        common.showLessOfYourFoods()
        let access = CanopyAIAccess.shared
        withAnimation(.snappy) {
            ai.ask(common.estimateQuery(trimmedQuery)) { text in
                if await access.runsHere() { return try await sources.estimateHere(text) }
                return try await (access.freeLeft == nil ? sources.estimateText : sources.previewDescription)(text)
            }
        }
        if access.tellsNow() { notice = .moved(redo: askAgain) }
    }

    private func askAgain() { ai.askAgain(with: sources.estimateText) }

    private func estimate(_ photos: [Data]) {
        estimate {
            let portions = try await sources.estimatePhotos(photos)
            if portions.contains(where: \.food.isEstimatedHere), CanopyAIAccess.shared.tellsNow() {
                notice = .moved(redo: { redo(portions, from: photos) })
            }
            return portions
        }
    }

    /// Swaps this iPhone's estimate for a Pro one.
    private func redo(_ old: [CanopyPortion], from photos: [Data]) {
        let ids = Set(old.map(\.id))
        found.removeAll { ids.contains($0.id) }
        picked.removeAll { ids.contains($0.id) }
        estimate(photos)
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
