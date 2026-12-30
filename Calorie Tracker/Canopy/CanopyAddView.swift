import SwiftUI

/// The plus tab: one search bar for everything, and the foods you eat most below it.
struct CanopyAddView: View {
    enum Method { case camera, barcode, manual }

    enum Shelf: String, CaseIterable, Identifiable {
        case recent = "Recent", saved = "Saved", recipes = "Recipes"
        /// Only while the PCC menu is turned on.
        case menu = "Menu"
        var id: String { rawValue }
    }

    let caloriesLeft: Int?
    let calorieGoal: Int
    let caloriesEaten: Int
    let caloriesBurned: Int
    let goalType: ContentView.GoalType
    /// Nil when protein isn't tracked.
    let protein: CanopyProteinToday?
    /// The rest of what is tracked, for the panel beside the foods on an iPad.
    let otherNutrients: [CanopyNutrientToday]
    let openingMeal: MealGroup
    /// The meal for this moment, checked again each minute while the page is open.
    let mealNow: () -> MealGroup
    /// Changes when the library needs rebuilding.
    let libraryVersion: Int
    let sources: CanopyFoodSources
    /// Asks AI in a way that carries on after leaving the page.
    let lookUpLater: (String) async throws -> [CanopyPortion]
    /// The words asked about are gone from the search bar. True when the answer is still wanted.
    let onLeaveLookup: (Bool) -> Void
    let isWaitingForConnection: Bool
    @Binding var shelf: Shelf
    /// Food from Siri to search for. Cleared once it's in the search bar.
    @Binding var searchRequest: String?
    /// The meal a reminder was for. Cleared once it's picked.
    @Binding var mealRequest: MealGroup?
    @Binding var savedFoods: [QuickAddFood]
    let recipes: [Recipe]
    let onLog: ([CanopyPortion], MealGroup) -> Void
    let onDetails: (CanopyFood) -> Void
    let onSaveFood: (CanopyPortion) -> Void
    let onDeleteSaved: (QuickAddFood) -> Void
    let onDeleteRecipe: (Recipe) -> Void
    /// Opens a saved food to edit, or a new one.
    let onEditSaved: (QuickAddFood?) -> Void
    /// Opens a recipe to edit, or a new one.
    let onEditRecipe: (Recipe?) -> Void
    /// Opens a copy of a recipe to change and save.
    let onDuplicateRecipe: (Recipe) -> Void
    let onSaveRecipe: (Recipe) -> Void
    /// Opens a recipe's page, to adjust its ingredients and log it.
    let onOpenRecipe: (Recipe) -> Void
    let onMethod: (Method) -> Void
    let onStartPicking: () -> Void

    @State private var library = CanopyFoodLibrary()
    @State private var query = ""
    @State private var picked: [CanopyPortion] = []
    @State private var amountDraft = CanopyAmountDraft()
    @State private var pickedMeal: MealGroup?
    @State private var latestMeal: MealGroup?
    /// From a reminder, which comes after the meal's usual time.
    @State private var remindedMeal: MealGroup?
    /// Shows every recent food instead of the first few.
    @State private var showsAllRecent = false
    @State private var common = CanopyCommonSearch()
    @State private var ai = CanopyAISearch()
    @State private var submittedQuery: String?
    @State private var categories = CanopyFoodCategories()
    @AppStorage(CanopyMenuStore.enabledKey) private var showsMenu = false
    @AppStorage("pccMenuVenue") private var menuVenue = DiningVenue.fourWinds
    /// Nil follows the time of day.
    @State private var pickedMenuMeal: NutrisliceMenuService.MenuType?
    @State private var isTyping = false
    @Environment(\.canopyPad) private var pad
    @Environment(\.dynamicTypeSize) private var typeSize

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var currentMeal: MealGroup { remindedMeal ?? latestMeal ?? openingMeal }
    private var meal: MealGroup { pickedMeal ?? currentMeal }
    private var isBrowsing: Bool { trimmedQuery.isEmpty && common.scope == nil }
    private var shownShelf: Shelf { shelf == .menu && !showsMenu ? .recent : shelf }

    private var menuKey: CanopyMenuStore.Key {
        let meal: NutrisliceMenuService.MenuType = switch currentMeal {
        case .breakfast: .breakfast
        case .lunch: .lunch
        case .dinner: .dinner
        case .snack: CanopyMenuStore.shared.mealNow
        }
        return .init(venue: menuVenue, meal: pickedMenuMeal ?? meal)
    }
    /// Nil until the menu is on screen or searched, so it isn't downloaded before then.
    private var neededMenu: CanopyMenuStore.Key? { showsMenu && (shownShelf == .menu || !isBrowsing) ? menuKey : nil }
    private var menuFoods: [CanopyFood] { showsMenu ? CanopyMenuStore.shared.foods(of: menuKey) : [] }

    var body: some View {
        CanopyScreen(
            title: "Add",
            // A subtitle that changes loses its size limit at accessibility sizes, and would jump out of the bar.
            subtitle: isBrowsing || typeSize.isAccessibilitySize ? nil : leftText(picked),
            collapsedSubtitle: leftText(picked),
            liveSubtitle: { amountDraft.portion == nil ? nil : leftText(amountDraft.applied(to: picked)) },
            showsHeader: isBrowsing,
            wideBar: AnyView(searchBar)
        ) {
            header
        } rows: {
            if trimmedQuery.isEmpty && common.scope == nil {
                shelves
            } else {
                CanopySearchResults(query: trimmedQuery, library: library, common: common, ai: ai, isWaitingForConnection: isWaitingForConnection, picked: $picked, diningMenu: showsMenu ? (menuKey.title, menuFoods) : nil, onRestaurant: openRestaurant, onAskAI: { askAI() }, onGetPro: askAgain, onOpenRecipe: onOpenRecipe) { rowMenu($0) }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if pad?.isWide != true { searchBar }
        }
        .canopyLogTray(picked: $picked, meal: Binding(get: { meal }, set: { pickedMeal = $0 }), onSaveRecipe: savePickedAsRecipe) {
            onLog(picked, meal)
            finish()
        }
        .environment(\.canopyAmountDraft, amountDraft)
        .canopySubscribeSheet(Bindable(CanopyAIAccess.shared).asking)
        .toolbar {
            // Beside search on an iPhone, where the plus is the camera.
            if !CanopyPlusLabel.canBeCamera {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Enter manually", systemImage: "square.and.pencil") { Haptics.impact(.light); onMethod(.manual) }
                }
            }
        }
        .animation(.snappy, value: picked.isEmpty)
        .animation(.snappy, value: isTyping)
        .task {
            while !Task.isCancelled {
                let now = mealNow()
                if latestMeal != now {
                    if latestMeal != nil { remindedMeal = nil }
                    latestMeal = now
                }
                // After midnight, a menu left open is yesterday's.
                if let neededMenu { await CanopyMenuStore.shared.load(neededMenu, retries: false) }
                try? await Task.sleep(for: .seconds(60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)))
            }
        }
        .task(id: neededMenu) {
            if let neededMenu { await CanopyMenuStore.shared.load(neededMenu) }
        }
        .onChange(of: currentMeal) { pickedMenuMeal = nil }
        .onChange(of: openingMeal) {
            latestMeal = nil
            remindedMeal = nil
        }
        .onChange(of: mealRequest, initial: true) { _, meal in
            guard let meal else { return }
            // Foods already picked stay, now for this meal.
            remindedMeal = meal
            pickedMeal = nil
            shelf = .recent
            common.scope = nil
            query = ""
            mealRequest = nil
        }
        .onChange(of: picked.isEmpty) { _, isEmpty in
            if !isEmpty { onStartPicking() }
        }
        // Someone with a few free tries gets an estimate while typing, which counts only once it's logged.
        .task(id: trimmedQuery) {
            let text = trimmedQuery
            guard CanopyAIAccess.shared.freeLeft != nil, AIConsent.food.isAllowed, common.scope == nil else { return }
            await common.search(text)
            guard !Task.isCancelled, common.scope == nil else { return }
            await ai.preview(text, library: library, common: common, with: sources.previewDescription)
        }
        .task(id: libraryVersion) {
            library = sources.library()
            common.learnBrands(of: library.foods)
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
            if LocalFoodSearch(query: text, library: library.foods, served: menuFoods, common: common).needsAI {
                askAI(byItself: true)
            }
        }
        .onChange(of: common.estimateQuery(trimmedQuery)) { _, text in
            submittedQuery = nil
            // Emptying the bar moves on to another food. Rewording the same one replaces what was asked.
            onLeaveLookup(text.isEmpty)
            ai.textChanged(to: text)
        }
        .onChange(of: searchRequest, initial: true) { _, text in
            guard let text else { return }
            onLeaveLookup(true)
            common.scope = nil
            query = text
            searchRequest = nil
        }
        .onAppear {
            categories.load()
            CanopyCamera.shared.prepare()
            _ = CommonFoods.shared
        }
    }

    private func leftText(_ planned: [CanopyPortion]) -> String? {
        caloriesLeft.map { $0 - planned.reduce(0) { $0 + $1.calories } }.map { $0 >= 0 ? "\($0.formatted()) left" : "\((-$0).formatted()) over goal" }
    }

    private var searchBar: some View {
        CanopySearchBar(
            text: $query, common: common,
            isTyping: $isTyping,
            onSubmit: submitSearch,
            onBarcode: { onMethod(.barcode) },
            onPhoto: { onMethod(.camera) },
            onManual: CanopyPlusLabel.canBeCamera ? { onMethod(.manual) } : nil
        )
    }

    // MARK: Header

    private var header: some View {
        CanopyLeftHeader(
            caloriesLeftNow: caloriesLeft, caloriesEaten: caloriesEaten, calorieGoal: calorieGoal,
            caloriesBurned: caloriesBurned, goalType: goalType, protein: protein,
            otherNutrients: otherNutrients, picked: picked,
            draft: amountDraft
        )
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
        guard !access.isLocked else { return access.asking = .typed }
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
        guard !CanopyAIAccess.shared.isLocked else {
            CanopyAIAccess.shared.asking = .typed
            return
        }
        common.showLessOfYourFoods()
        let access = CanopyAIAccess.shared
        withAnimation(.snappy) {
            ai.ask(common.estimateQuery(trimmedQuery)) { text in
                if await access.runsHere() { return try await sources.estimateHere(text) }
                // Without a connection it waits like a photo does, which a preview can't.
                if access.freeLeft != nil, await !AIJobAPI.isOffline() { return try await sources.previewDescription(text) }
                return try await lookUpLater(text)
            }
        }
        if access.tellsNow() { access.notice = .moved(redo: askAgain) }
    }

    private func askAgain() { ai.askAgain(with: lookUpLater) }

    // MARK: Shelves

    @ViewBuilder
    private var shelves: some View {
        Picker("Foods", selection: Binding(get: { shownShelf }, set: { shelf = $0 })) {
            ForEach(Shelf.allCases.filter { $0 != .menu || showsMenu }) { Text($0.rawValue).tag($0) }
        }
        .canopySegmented()
        .canopyMenuBox()
        .sensoryFeedback(.selection, trigger: shelf)
        .labelsHidden()
        .canopyFirstRow()
        .listRowSeparator(.hidden)

        switch shownShelf {
        case .recent: recentFoods
        case .saved: savedShelf
        case .recipes: recipeShelf
        case .menu:
            CanopyMenuShelf(
                store: .shared,
                venue: $menuVenue,
                meal: Binding(get: { menuKey.meal }, set: { pickedMenuMeal = $0 }),
                picked: $picked,
                onLookUp: { query = $0 }
            ) { rowMenu($0) }
        }
    }

    /// Not the meal being logged to: changing that must not swap out the food just picked.
    private var suggestions: [CanopyFood] { library.suggestions[currentMeal] ?? [] }

    private var recentBeyondSuggestions: [CanopyFood] {
        let shown = Set(suggestions.map(\.id))
        return library.recent.filter { !shown.contains($0.id) }
    }

    /// A few until asked for more; five when there is nothing to suggest yet.
    private var few: Int { suggestions.isEmpty ? 5 : 3 }
    private var hidesSomeRecent: Bool { !showsAllRecent && recentBeyondSuggestions.count > few }

    @ViewBuilder
    private var recentFoods: some View {
        let recent = recentBeyondSuggestions

        if !suggestions.isEmpty {
            CanopyFoodHeading(title: "\(currentMeal.title) suggestions", symbol: Canopy.symbol(for: currentMeal), meal: currentMeal)
            ForEach(suggestions) { pickRow($0, isSuggested: true, isLast: $0.id == suggestions.last?.id) }
        }
        if library.recent.isEmpty {
            empty("Foods you log show up here, ready to log again.")
        } else if !recent.isEmpty {
            CanopyFoodHeading(title: "Recently logged", symbol: "clock")
            let shown = hidesSomeRecent ? Array(recent.prefix(few)) : recent
            ForEach(shown) { pickRow($0, isLast: !hidesSomeRecent && $0.id == shown.last?.id) }
            if hidesSomeRecent {
                Button { withAnimation(.snappy) { showsAllRecent = true } } label: {
                    Text("Show more")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Canopy.accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .canopyTap(.plain)
                .canopyCardRow(.last, vertical: 0)
            }
        }
    }

    @ViewBuilder
    private var savedShelf: some View {
        let byID = Dictionary(library.foods.compactMap { food -> (UUID, CanopyFood)? in
            if case let .saved(id) = food.origin { (id, food) } else { nil }
        }, uniquingKeysWith: { first, _ in first })
        if savedFoods.isEmpty {
            Button { onEditSaved(nil) } label: { CanopyRow("New saved food", symbol: "bookmark", showsChevron: true) }
                .canopyTap(.plain)
            empty("Save foods you eat often to find them here.")
        }
        let groups = QuickAddSectionClassifier.Section.allCases
            .map { category in (category: category, foods: savedFoods.filter { categories.category(of: $0) == category }) }
            .filter { !$0.foods.isEmpty }
        ForEach(groups, id: \.category) { category, foods in
            // The plus sits on whichever group comes first.
            if category == groups.first?.category {
                CanopyFoodHeading(title: category.title, symbol: "bookmark", addLabel: "New saved food") { onEditSaved(nil) }
            } else {
                CanopyFoodHeading(title: category.title, symbol: "bookmark")
            }
            Group {
                ForEach(foods) { saved in
                    pickRow(byID[saved.id] ?? CanopyFood(saved), isLast: saved.id == foods.last?.id)
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(saved) }
                                .tint(.red)
                            Button("Edit", systemImage: "pencil") { onEditSaved(saved) }.tint(Canopy.accent)
                        }
                }
                .onMove { move(foods, from: $0, to: $1) }
            }
        }
    }

    @ViewBuilder
    private var recipeShelf: some View {
        if recipes.isEmpty {
            Button { onEditRecipe(nil) } label: { CanopyRow("New recipe", symbol: "list.bullet.clipboard", showsChevron: true) }
                .canopyTap(.plain)
            empty("Build a recipe from its ingredients, then log any amount of it.")
        } else {
            // Not the meal being logged to, for the same reason as the suggestions.
            let (usual, others) = library.recipes(for: currentMeal)
            // The plus sits on whichever group comes first.
            if usual.isEmpty || others.isEmpty {
                CanopyFoodHeading(title: "Your recipes", symbol: "book.closed", addLabel: "New recipe") { onEditRecipe(nil) }
                recipeRows(usual + others)
            } else {
                CanopyFoodHeading(
                    title: "Your \(currentMeal.pluralTitle)", symbol: Canopy.symbol(for: currentMeal), meal: currentMeal,
                    addLabel: "New recipe"
                ) { onEditRecipe(nil) }
                recipeRows(usual)
                CanopyFoodHeading(title: "Other recipes", symbol: "book.closed")
                recipeRows(others)
            }
        }
    }

    private func recipeRows(_ foods: [CanopyFood]) -> some View {
        ForEach(foods) { food in
            pickRow(food, isLast: food.id == foods.last?.id)
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) { deleteRecipe(food) }
                        .tint(.red)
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

    private func pickRow(_ food: CanopyFood, isSuggested: Bool = false, isLast: Bool) -> some View {
        CanopyPickRow(food: food, picked: $picked, restaurant: common.brand(for: food), onOpenRecipe: onOpenRecipe, place: isLast ? .last : .middle).contextMenu {
            rowMenu(food)
            if isSuggested {
                Button("Suggest less for \(currentMeal.title.lowercased())", systemImage: "hand.thumbsdown") {
                    changeSuggestions { $0.add(food.name, at: currentMeal) }
                }
            } else if CanopyLessSuggested.load().request(for: food.name, at: currentMeal) != nil {
                Button("Suggest normally for \(currentMeal.title.lowercased())", systemImage: "arrow.uturn.backward") {
                    changeSuggestions { $0.remove(food.name, at: currentMeal) }
                }
            }
        }
    }

    private func changeSuggestions(_ change: (inout CanopyLessSuggested) -> Void) {
        var less = CanopyLessSuggested.load()
        change(&less)
        less.save()
        Haptics.selection()
        withAnimation(.snappy) { library = sources.library() }
        common.learnBrands(of: library.foods)
    }

    @ViewBuilder
    private func rowMenu(_ food: CanopyFood) -> some View {
        switch food.origin {
        case let .recipe(recipe):
            addUnchangedButton(food)
            Button("Edit recipe", systemImage: "pencil") { onEditRecipe(recipe) }
            Button("Duplicate recipe", systemImage: "plus.square.on.square") { onDuplicateRecipe(recipe) }
            Button("Delete recipe", systemImage: "trash", role: .destructive) { deleteRecipe(food) }
                .tint(.red)
        case let .saved(id):
            Button("Details", systemImage: "info.circle") { onDetails(food) }
            if let saved = savedFoods.first(where: { $0.id == id }) {
                Button("Edit saved food", systemImage: "pencil") { onEditSaved(saved) }
                Menu("Move to", systemImage: "folder") {
                    ForEach(QuickAddSectionClassifier.Section.allCases, id: \.self) { category in
                        Button(category.title) {
                            guard categories.category(of: saved) != category else { return }
                            withAnimation(.snappy) { categories.set(category, for: saved) }
                            Haptics.selection()
                        }
                    }
                }
                Button("Delete saved food", systemImage: "trash", role: .destructive) { delete(saved) }
                    .tint(.red)
            }
        case .logged, .packaged, .estimate:
            if food.recipe != nil {
                addUnchangedButton(food)
            } else {
                Button("Details", systemImage: "info.circle") { onDetails(food) }
                Button("Save to my foods", systemImage: "bookmark") { onSaveFood(CanopyPortion(food)) }
            }
        }
    }

    /// Skips the recipe's page, for logging it as it is along with other foods.
    @ViewBuilder
    private func addUnchangedButton(_ food: CanopyFood) -> some View {
        if !picked.contains(where: { $0.id == food.id }) {
            Button("Select without changes", systemImage: "checkmark.circle") {
                withAnimation(.snappy) { picked.append(CanopyPortion(food)) }
                Haptics.selection()
            }
        }
    }

    private func delete(_ saved: QuickAddFood) {
        withAnimation(.snappy) {
            picked.removeAll { if case .saved(saved.id) = $0.food.origin { true } else { false } }
        }
        onDeleteSaved(saved)
    }

    private func deleteRecipe(_ food: CanopyFood) {
        guard case let .recipe(recipe) = food.origin else { return }
        withAnimation(.snappy) { picked.removeAll { $0.id == food.id } }
        onDeleteRecipe(recipe)
    }

    /// Reorders one category inside the full list, leaving the others where they are.
    private func move(_ foods: [QuickAddFood], from source: IndexSet, to destination: Int) {
        var moved = foods
        moved.move(fromOffsets: source, toOffset: destination)
        guard moved.map(\.id) != foods.map(\.id) else { return }
        Haptics.selection()
        let ids = Set(foods.map(\.id))
        var next = moved.makeIterator()
        savedFoods = savedFoods.map { ids.contains($0.id) ? next.next() ?? $0 : $0 }
    }

    // MARK: Log

    /// The new recipe takes the place of the foods it was made from, ready to log.
    private func savePickedAsRecipe(_ name: String) {
        let recipe = Recipe(name: name, portions: picked)
        onSaveRecipe(recipe)
        Haptics.notification(.success)
        withAnimation(.snappy) {
            picked = [CanopyPortion(CanopyFood(recipe))]
            shelf = .recipes
            common.scope = nil
            query = ""
        }
    }

    private func finish() {
        isTyping = false
        withAnimation(.snappy) {
            picked = []
            pickedMeal = nil
            remindedMeal = nil
            // What was just logged decides the next meal.
            latestMeal = nil
            showsAllRecent = false
            common.scope = nil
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
        describeIDs = saved.describeIDs ?? []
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

    private func save() {
        guard let data = try? JSONEncoder().encode(chosen) else { return }
        UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: Self.key)
    }
}
