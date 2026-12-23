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

    @State private var recipe: Recipe
    @State private var name: String
    @State private var meal: MealGroup
    @State private var isAdding = false
    @State private var replacing: RecipeIngredient?
    @State private var shareItem: ShareImage?
    @Environment(\.dismiss) private var dismiss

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
        onDone: @escaping (Recipe, MealGroup) -> Void
    ) {
        self.mode = mode
        self.nutrients = nutrients
        self.sources = sources
        self.onDelete = onDelete
        self.onDone = onDone
        let start: Recipe? = switch mode {
        case let .edit(recipe): recipe
        case let .log(recipe): recipe
        case let .entry(_, recipe): recipe
        }
        _recipe = State(initialValue: start ?? Recipe(name: ""))
        _name = State(initialValue: start?.name ?? "")
        if case let .entry(entry, _) = mode { _meal = State(initialValue: entry.mealGroup) } else { _meal = State(initialValue: meal) }
    }

    private var isEditing: Bool { if case .edit = mode { true } else { false } }

    private var title: String {
        switch mode {
        case .edit(nil): "New recipe"
        case .edit: "Edit recipe"
        case .log: "Log recipe"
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
                Text(name).font(.title3.weight(.semibold)).foregroundStyle(Canopy.ink)
            }

            CanopySectionTitle(title: isEditing ? "Makes" : "How much")
            CanopyAmountControl(amount: amount, unit: recipe.servingUnit)
                .listRowSeparator(.hidden)
            if isEditing {
                LabeledContent("Unit") {
                    HStack(spacing: 4) {
                        TextField("serving", text: $recipe.servingUnit)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .submitLabel(.done)
                        Menu("Units", systemImage: "chevron.up.chevron.down") {
                            ForEach(["serving", "oz", "g", "cup", "piece"], id: \.self) { unit in
                                Button(unit) { recipe.servingUnit = unit }
                            }
                        }
                        .labelStyle(.iconOnly)
                        .font(.footnote)
                    }
                }
            } else {
                CanopySectionTitle(title: "Meal")
                CanopyMealPicker(meal: $meal).listRowSeparator(.hidden)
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
                .foregroundStyle(.red)
                .padding(.top, 8)
            }
        }
        .animation(.snappy, value: recipe.ingredients.map(\.id))
        .safeAreaBar(edge: .bottom) {
            CanopyMainButton(title: actionTitle) {
                onDone(finished, meal)
                dismiss()
            }
            .disabled(recipe.ingredients.isEmpty || (isEditing && name.trimmingCharacters(in: .whitespaces).isEmpty))
        }
        .toolbar {
            if !recipe.ingredients.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Share", systemImage: "square.and.arrow.up") { Haptics.impact(.light); share() }
                }
            }
        }
        .canopyKeyboardDone()
        .sheet(isPresented: $isAdding) {
            CanopySheet {
                CanopyIngredientPicker(title: "Add ingredients", allowsMany: true, sources: sources) { portions in
                    recipe.ingredients += portions.map { RecipeIngredient($0) }
                }
            }
        }
        .sheet(item: $replacing) { old in
            CanopySheet {
                CanopyIngredientPicker(title: "Replace \(old.name)", allowsMany: false, sources: sources) { portions in
                    guard let new = portions.first, let index = recipe.ingredients.firstIndex(where: { $0.id == old.id }) else { return }
                    recipe.ingredients[index] = RecipeIngredient(new)
                }
            }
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

    /// While editing, the amount is what the ingredients make. Otherwise it is what was eaten, so the ingredients follow it.
    private var amount: Binding<Double> {
        Binding(
            get: { recipe.servingAmount },
            set: { new in
                guard new > 0 else { return }
                if isEditing { recipe.servingAmount = new } else { recipe = recipe.scaled(by: new / recipe.servingAmount) }
            }
        )
    }

    private func ingredientRow(_ ingredient: Binding<RecipeIngredient>) -> some View {
        let item = ingredient.wrappedValue
        return HStack(spacing: 12) {
            FoodLogIconView(token: FoodIconMLMapper.icon(for: item.name), accent: Canopy.accent, size: 26)
                .frame(width: 38, height: 38)
                .background(Canopy.fill, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).foregroundStyle(Canopy.ink).lineLimit(2)
                Text("\(item.loggedCalories.formatted()) cal")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Canopy.secondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            CanopyServingButton(
                name: item.name,
                amount: item.loggedServingAmount,
                unit: item.servingUnit,
                caloriesPerUnit: Double(item.baseCalories) / item.baseServingAmount
            ) { new in
                withAnimation(.snappy) { ingredient.wrappedValue.logMultiplier = new / item.baseServingAmount }
            }
            .layoutPriority(1)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button("Delete", systemImage: "trash", role: .destructive) { recipe.ingredients.removeAll { $0.id == item.id } }
            Button("Replace", systemImage: "arrow.triangle.2.circlepath") { replacing = item }.tint(Canopy.accent)
        }
        .contextMenu {
            Button("Replace", systemImage: "arrow.triangle.2.circlepath") { replacing = item }
            Button("Delete", systemImage: "trash", role: .destructive) { recipe.ingredients.removeAll { $0.id == item.id } }
        }
    }

    private func share() {
        let renderer = ImageRenderer(content: RecipeShareCard(recipe: finished, trackedNutrientKeys: nutrients.map(\.key)))
        renderer.scale = 3
        shareItem = renderer.uiImage.map(ShareImage.init)
    }
}

/// The plus tab's search, picking ingredients instead of logging.
struct CanopyIngredientPicker: View {
    let title: String
    let allowsMany: Bool
    let sources: CanopyFoodSources
    let onPick: ([CanopyPortion]) -> Void

    @State private var library = CanopyFoodLibrary()
    @State private var query = ""
    @State private var isAI = false
    @State private var picked: [CanopyPortion] = []
    /// Foods from a barcode or AI, kept at the top of the list.
    @State private var found: [CanopyFood] = []
    @State private var packaged = CanopyPackagedSearch()
    @State private var photoSource: PlateImagePickerView.Source?
    @State private var isScanning = false
    @State private var isWorking = false
    @State private var errorText: String?
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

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
                ForEach(found) { CanopyPickRow(food: $0, picked: $picked) }
            }
            if isAI {
                Text("Describe the ingredients in your own words, then tap Go.")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .listRowSeparator(.hidden)
            } else if trimmedQuery.isEmpty {
                CanopySectionTitle(title: "Your foods")
                ForEach(library.foods.prefix(40)) { CanopyPickRow(food: $0, picked: $picked) }
            } else {
                CanopySearchResults(query: trimmedQuery, library: library, packaged: packaged, picked: $picked, onEstimate: estimateText) { _ in EmptyView() }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            CanopySearchBar(
                text: $query,
                isAI: $isAI,
                isTyping: $isTyping,
                onSubmit: { if isAI { estimateText() } },
                onBarcode: { isScanning = true },
                onPhoto: { photoSource = $0 }
            )
        }
        .safeAreaBar(edge: .bottom) {
            if !picked.isEmpty, !isTyping {
                CanopyMainButton(title: allowsMany ? "Add \(picked.count) \(picked.count == 1 ? "ingredient" : "ingredients")" : "Replace") {
                    onPick(picked)
                    dismiss()
                }
            }
        }
        .onChange(of: picked.map(\.id)) { _, ids in
            if !allowsMany, ids.count > 1 { picked.removeFirst(ids.count - 1) }
        }
        .task { library = sources.library() }
        .task(id: isAI ? "" : trimmedQuery) { await packaged.search(isAI ? "" : trimmedQuery) }
        .fullScreenCover(item: $photoSource) { source in
            PlateImagePickerView(
                source: source,
                onPicked: { data in photoSource = nil; estimate { try await sources.estimatePhotos([data]) } },
                onCancel: { photoSource = nil },
                selectionLimit: AIFoodPhotoService.maxImagesPerRequest,
                onPickedMultiple: { images in photoSource = nil; estimate { try await sources.estimatePhotos(images) } }
            )
        }
        .sheet(isPresented: $isScanning) {
            CanopySheet {
                CanopyBarcodeScreen(isLookingUp: false, didScan: isWorking) { code in
                    guard isScanning, !isWorking else { return }
                    isScanning = false
                    estimate { [CanopyPortion(try await sources.lookUpBarcode(code))] }
                }
            }
        }
    }

    private func estimateText() {
        let text = trimmedQuery
        guard !text.isEmpty else { return }
        isTyping = false
        query = ""
        isAI = false
        estimate { try await sources.estimateText(text) }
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
