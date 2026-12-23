import SwiftUI

/// The plus tab: one search bar for everything, and the foods you eat most below it.
struct CanopyAddView: View {
    enum Method { case camera, photoLibrary, barcode, manual, exercise }

    enum Shelf: String, CaseIterable, Identifiable {
        case recent = "Recent", saved = "Saved", recipes = "Recipes"
        var id: String { rawValue }
    }

    let caloriesLeft: Int?
    let calorieGoal: Int
    let caloriesEaten: Int
    let currentMeal: MealGroup
    /// Changes when the library needs rebuilding.
    let libraryVersion: Int
    let sources: CanopyFoodSources
    @Binding var isAI: Bool
    @Binding var shelf: Shelf
    @Binding var savedFoods: [QuickAddFood]
    @Binding var recipes: [Recipe]
    let onLog: ([CanopyPortion], MealGroup) -> Void
    let onDetails: (CanopyFood) -> Void
    let onSaveFood: (CanopyPortion) -> Void
    /// Opens a saved food to edit, or a new one.
    let onEditSaved: (QuickAddFood?) -> Void
    /// Opens a recipe to edit, or a new one.
    let onEditRecipe: (Recipe?) -> Void
    /// Opens a recipe to log with different ingredients this time.
    let onAdjustRecipe: (Recipe) -> Void
    let onEstimate: (String) -> Void
    let onMethod: (Method) -> Void

    @State private var library = CanopyFoodLibrary()
    @State private var query = ""
    @State private var picked: [CanopyPortion] = []
    @State private var pickedMeal: MealGroup?
    @State private var packaged = CanopyPackagedSearch()
    @State private var categories = CanopyFoodCategories()
    @FocusState private var isTyping: Bool

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var meal: MealGroup { pickedMeal ?? currentMeal }
    private var plannedCalories: Int { picked.reduce(0) { $0 + $1.calories } }
    private var leftAfter: Int? { caloriesLeft.map { $0 - plannedCalories } }
    private var isBrowsing: Bool { trimmedQuery.isEmpty && !isAI }

    var body: some View {
        CanopyScreen(
            title: "Add",
            subtitle: isBrowsing ? nil : leftText,
            collapsedSubtitle: leftText,
            showsHeader: isBrowsing
        ) {
            header
        } rows: {
            if isAI {
                estimate
            } else if trimmedQuery.isEmpty {
                shelves
            } else {
                CanopySearchResults(query: trimmedQuery, library: library, packaged: packaged, picked: $picked, onEstimate: submitEstimate) { rowMenu($0) }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            CanopySearchBar(
                text: $query,
                isAI: $isAI,
                isTyping: $isTyping,
                onSubmit: { if isAI { submitEstimate() } },
                onBarcode: { onMethod(.barcode) },
                onPhoto: { onMethod($0 == .camera ? .camera : .photoLibrary) }
            )
        }
        .safeAreaBar(edge: .bottom) {
            if !picked.isEmpty, !isTyping { tray }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Enter manually", systemImage: "square.and.pencil") { Haptics.impact(.light); onMethod(.manual) }
                Button("Add exercise", systemImage: "figure.run") { Haptics.impact(.light); onMethod(.exercise) }
            }
        }
        .animation(.snappy, value: picked.isEmpty)
        .animation(.snappy, value: isTyping)
        .task(id: libraryVersion) { library = sources.library() }
        .task(id: isAI ? "" : trimmedQuery) { await packaged.search(isAI ? "" : trimmedQuery) }
        .onAppear { categories.load() }
    }

    private var leftText: String? {
        leftAfter.map { $0 >= 0 ? "\($0.formatted()) left" : "\((-$0).formatted()) over goal" }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(leftAfter.map { abs($0).formatted() } ?? "--")
                    .font(.system(.largeTitle, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.white)
                Text((leftAfter ?? 0) < 0 ? "over goal" : "calories left")
                    .foregroundStyle(Canopy.headSecondary)
            }
            CanopyBar(
                progress: Double(caloriesEaten) / Double(max(calorieGoal, 1)),
                planned: Double(plannedCalories) / Double(max(calorieGoal, 1)),
                color: Canopy.arc,
                track: Canopy.headTrack,
                height: 8
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy, value: plannedCalories)
        .accessibilityElement(children: .combine)
    }

    // MARK: AI

    @ViewBuilder
    private var estimate: some View {
        CanopySectionTitle(title: "Estimate with AI")
        Text("Say what you ate in your own words, like “two eggs, buttered toast and a latte”. You check the foods and servings before anything is logged.")
            .font(.subheadline)
            .foregroundStyle(Canopy.secondary)
            .listRowSeparator(.hidden)
        Button(action: submitEstimate) {
            Label("Estimate", systemImage: "sparkles")
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .canopyTap(.glassProminent)
        .tint(Canopy.button)
        .disabled(trimmedQuery.isEmpty)
        .listRowSeparator(.hidden)
        Button { onMethod(.camera) } label: {
            CanopyRow("Take a photo", subtitle: "Your plate, a menu or a nutrition label", symbol: "camera", showsChevron: true)
        }
        .canopyTap(.plain)
        Button { onMethod(.photoLibrary) } label: {
            CanopyRow("Choose photos", subtitle: "Screenshots work too", symbol: "photo.on.rectangle", showsChevron: true)
        }
        .canopyTap(.plain)
    }

    private func submitEstimate() {
        guard !trimmedQuery.isEmpty else { return }
        onEstimate(trimmedQuery)
        isTyping = false
        withAnimation(.snappy) {
            query = ""
            isAI = false
        }
    }

    // MARK: Shelves

    @ViewBuilder
    private var shelves: some View {
        Picker("Foods", selection: $shelf) {
            ForEach(Shelf.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .sensoryFeedback(.selection, trigger: shelf)
        .labelsHidden()
        .listRowSeparator(.hidden)

        switch shelf {
        case .recent: recentFoods
        case .saved: savedShelf
        case .recipes: recipeShelf
        }
    }

    @ViewBuilder
    private var recentFoods: some View {
        let usual = library.usual[meal] ?? []
        if !usual.isEmpty {
            CanopySectionTitle(title: usualTitle)
            ForEach(usual) { pickRow($0) }
        }
        let shown = Set(usual.map { $0.name.lowercased() })
        let recent = library.foods.filter { !shown.contains($0.name.lowercased()) }.prefix(usual.isEmpty ? 20 : 12)
        if library.foods.isEmpty {
            empty("Foods you log show up here, ready to log again.")
        } else if !recent.isEmpty {
            CanopySectionTitle(title: "Recent foods")
            ForEach(recent) { pickRow($0) }
        }
    }

    private var usualTitle: String {
        switch meal {
        case .breakfast: return "Your usual breakfasts"
        case .lunch: return "Your usual lunches"
        case .dinner: return "Your usual dinners"
        case .snack: return "Your usual snacks"
        }
    }

    @ViewBuilder
    private var savedShelf: some View {
        let byID = Dictionary(library.foods.compactMap { food -> (UUID, CanopyFood)? in
            if case let .saved(id) = food.origin { (id, food) } else { nil }
        }, uniquingKeysWith: { first, _ in first })
        Button { onEditSaved(nil) } label: { CanopyRow("New saved food", symbol: "bookmark", showsChevron: true) }
            .canopyTap(.plain)
        if savedFoods.isEmpty { empty("Save foods you eat often to find them here.") }
        ForEach(QuickAddSectionClassifier.Section.allCases, id: \.self) { category in
            let foods = savedFoods.filter { categories.category(of: $0) == category }
            if !foods.isEmpty {
                CanopySectionTitle(title: category.title)
                ForEach(foods) { saved in
                    pickRow(byID[saved.id] ?? CanopyFood(saved))
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(saved) }
                            Button("Edit", systemImage: "pencil") { onEditSaved(saved) }.tint(Canopy.accent)
                        }
                }
                .onMove { move(foods, from: $0, to: $1) }
            }
        }
    }

    @ViewBuilder
    private var recipeShelf: some View {
        Button { onEditRecipe(nil) } label: { CanopyRow("New recipe", symbol: "list.bullet.clipboard", showsChevron: true) }
            .canopyTap(.plain)
        if recipes.isEmpty { empty("Build a recipe from its ingredients, then log any amount of it.") }
        let foods = library.foods.filter { if case .recipe = $0.origin { true } else { false } }
        ForEach(foods) { food in
            pickRow(food)
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) { deleteRecipe(food) }
                    if let recipe = food.recipe {
                        Button("Edit", systemImage: "pencil") { onEditRecipe(recipe) }.tint(Canopy.accent)
                    }
                }
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Canopy.secondary)
            .padding(.top, 8)
            .listRowSeparator(.hidden)
    }

    private func pickRow(_ food: CanopyFood) -> some View {
        CanopyPickRow(food: food, picked: $picked).contextMenu { rowMenu(food) }
    }

    @ViewBuilder
    private func rowMenu(_ food: CanopyFood) -> some View {
        switch food.origin {
        case let .recipe(recipe):
            Button("Change ingredients this time", systemImage: "slider.horizontal.3") { onAdjustRecipe(recipe) }
            Button("Edit recipe", systemImage: "pencil") { onEditRecipe(recipe) }
            Button("Delete recipe", systemImage: "trash", role: .destructive) { deleteRecipe(food) }
        case let .saved(id):
            Button("Details", systemImage: "info.circle") { onDetails(food) }
            if let saved = savedFoods.first(where: { $0.id == id }) {
                Button("Edit saved food", systemImage: "pencil") { onEditSaved(saved) }
                Menu("Move to", systemImage: "folder") {
                    ForEach(QuickAddSectionClassifier.Section.allCases, id: \.self) { category in
                        Button(category.title) { withAnimation(.snappy) { categories.set(category, for: saved) } }
                    }
                }
                Button("Delete saved food", systemImage: "trash", role: .destructive) { delete(saved) }
            }
        case .logged, .packaged, .estimate:
            if let recipe = food.recipe {
                Button("Change ingredients this time", systemImage: "slider.horizontal.3") { onAdjustRecipe(recipe) }
            } else {
                Button("Details", systemImage: "info.circle") { onDetails(food) }
                Button("Save to my foods", systemImage: "bookmark") { onSaveFood(CanopyPortion(food)) }
            }
        }
    }

    private func delete(_ saved: QuickAddFood) {
        withAnimation(.snappy) {
            savedFoods.removeAll { $0.id == saved.id }
            picked.removeAll { if case .saved(saved.id) = $0.food.origin { true } else { false } }
        }
        categories.remove(saved.id)
    }

    private func deleteRecipe(_ food: CanopyFood) {
        guard case let .recipe(recipe) = food.origin else { return }
        withAnimation(.snappy) {
            recipes.removeAll { $0.id == recipe.id }
            picked.removeAll { $0.id == food.id }
        }
    }

    /// Reorders one category inside the full list, leaving the others where they are.
    private func move(_ foods: [QuickAddFood], from source: IndexSet, to destination: Int) {
        var moved = foods
        moved.move(fromOffsets: source, toOffset: destination)
        let ids = Set(foods.map(\.id))
        var next = moved.makeIterator()
        savedFoods = savedFoods.map { ids.contains($0.id) ? next.next() ?? $0 : $0 }
    }

    // MARK: Log

    private var tray: some View {
        VStack(spacing: 12) {
            CanopyMealPicker(meal: Binding(get: { meal }, set: { pickedMeal = $0 }))
            Button {
                onLog(picked, meal)
                finish()
            } label: {
                Text("Log \(plannedCalories.formatted()) cal to \(meal.title.lowercased())")
                    .font(.headline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .canopyTap(.glassProminent)
            .tint(Canopy.button)
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func finish() {
        isTyping = false
        withAnimation(.snappy) {
            picked = []
            pickedMeal = nil
            query = ""
        }
    }
}

extension CanopyFood {
    init(_ saved: QuickAddFood) {
        self.init(
            id: "saved-\(saved.id)",
            name: saved.name,
            source: "Saved",
            calories: saved.calories,
            nutrients: saved.nutrientValues,
            servingAmount: saved.servingAmount,
            servingUnit: saved.servingUnit,
            origin: .saved(saved.id)
        )
    }
}

/// Meals, snacks or desserts. Kept in the same setting the original saved foods screen uses.
struct CanopyFoodCategories {
    typealias Category = QuickAddSectionClassifier.Section
    private static let key = "quickAddSectionOverridesData"
    private var chosen: [String: String] = [:]
    /// Classifying is slow enough to notice with a long list, so each name is done once.
    private final class Predictions { var byFood: [String: Category] = [:] }
    private let predictions = Predictions()

    private func predicted(_ food: QuickAddFood) -> Category {
        let key = "\(food.name)|\(food.calories)|\(food.nutrientValues["g_protein"] ?? 0)|\(food.nutrientValues["g_sugar"] ?? 0)"
        if let known = predictions.byFood[key] { return known }
        let category = QuickAddSectionClassifier.shared.classify(food)
        predictions.byFood[key] = category
        return category
    }

    mutating func load() {
        let data = Data((UserDefaults.standard.string(forKey: Self.key) ?? "").utf8)
        chosen = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    func category(of food: QuickAddFood) -> Category {
        chosen[food.id.uuidString].flatMap(Category.init) ?? predicted(food)
    }

    mutating func set(_ category: Category, for food: QuickAddFood) {
        load()
        chosen[food.id.uuidString] = category == predicted(food) ? nil : category.rawValue
        save()
    }

    mutating func remove(_ id: UUID) {
        load()
        chosen[id.uuidString] = nil
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(chosen) else { return }
        UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: Self.key)
    }
}
