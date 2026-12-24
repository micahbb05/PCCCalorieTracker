import SwiftUI

extension ContentView {

    /// Below zero when over the goal, and nil while the goal is still loading.
    private var canopyCaloriesLeft: Int? { displayedCalorieGoal.map { $0 - totalCalories } }

    // MARK: - Plus tab

    var canopyAdd: some View {
        CanopyAddView(
            caloriesLeft: canopyCaloriesLeft,
            calorieGoal: calorieGoal,
            caloriesEaten: totalCalories,
            caloriesBurned: burnedCaloriesToday,
            goalType: goalTypeForDay(todayDayIdentifier),
            protein: activeNutrients.contains { $0.key == "g_protein" }
                ? CanopyProteinToday(eaten: totalNutrient(for: "g_protein"), goal: goalForNutrient("g_protein")) : nil,
            openingMeal: genericMealGroup(for: Date()),
            mealNow: { genericMealGroup(for: Date()) },
            libraryVersion: canopyLibraryVersion,
            sources: canopySources,
            shelf: $canopy.addShelf,
            searchRequest: $canopy.searchRequest,
            mealRequest: $canopy.mealRequest,
            savedFoods: $quickAddFoods,
            recipes: recipes,
            onLog: { logCanopyFoods($0, to: $1) },
            onDetails: { canopy.sheet = .review($0) },
            onSaveFood: saveCanopyFood,
            onDeleteSaved: deleteCanopySavedFood,
            onDeleteRecipe: deleteCanopyRecipe,
            onEditSaved: { canopy.sheet = .savedFood($0) },
            onEditRecipe: { canopy.sheet = .recipe($0) },
            onDuplicateRecipe: { canopy.sheet = .newRecipe($0.duplicated(besides: recipes)) },
            onSaveRecipe: saveCanopyRecipe,
            onOpenRecipe: { canopy.sheet = .logRecipe($0) },
            onMethod: startCanopyMethod,
            // The bar for the next food goes where the confirmation is.
            onStartPicking: { if canopy.undo != nil { withAnimation(.snappy) { canopy.undo = nil } } }
        )
    }

    private func startCanopyMethod(_ method: CanopyAddView.Method) {
        switch method {
        case .camera:
            CanopyCamera.shared.warmUp()
            aiFoodPhotoRequestedPickerSource = .camera
        case .barcode: openAddDestination(.barcode)
        case .manual: canopy.sheet = .manual
        case .exercise: isAddExerciseSheetPresented = true
        }
    }

    /// Shortcuts, widgets and links name the original screens, so point each at its place here.
    func openCanopyDestination(_ destination: AddDestination) {
        canopy.addPath = []
        switch destination {
        case .barcode: canopy.addPath = [.barcode]
        case .aiPhoto:
            CanopyCamera.shared.warmUp()
            aiFoodPhotoRequestedPickerSource = .camera
        case .quickAdd: canopy.addShelf = .saved
        case .manualEntry: canopy.sheet = .manual
        case .usdaSearch, .pccMenu: break
        }
    }

    // MARK: - Library

    private var canopyLibraryVersion: Int {
        var hasher = Hasher()
        for entry in entries {
            hasher.combine(entry.id)
            hasher.combine(entry.name)
            hasher.combine(entry.createdAt)
            hasher.combine(entry.mealGroup)
            hasher.combine(entry.calories)
            hasher.combine(entry.nutrientValues)
            hasher.combine(entry.servingAmount)
            hasher.combine(entry.servingUnit)
        }
        hasher.combine(dailyEntryArchive.count)
        hasher.combine(canopy.pastEdits)
        for recipe in recipes {
            hasher.combine(recipe.id)
            hasher.combine(recipe.name)
            hasher.combine(recipe.servingAmount)
            hasher.combine(recipe.servingUnit)
            for ingredient in recipe.ingredients {
                hasher.combine(ingredient.id)
                hasher.combine(ingredient.name)
                hasher.combine(ingredient.baseCalories)
                hasher.combine(ingredient.baseNutrients)
                hasher.combine(ingredient.loggedServingAmount)
                hasher.combine(ingredient.servingUnit)
            }
        }
        for food in quickAddFoods {
            hasher.combine(food.id)
            hasher.combine(food.name)
            hasher.combine(food.calories)
            hasher.combine(food.nutrientValues)
            hasher.combine(food.servingAmount)
            hasher.combine(food.servingUnit)
            hasher.combine(food.lastUsedAt)
        }
        hasher.combine(todayDayIdentifier)
        // Suggestions follow the clock.
        hasher.combine(Int(Date().timeIntervalSince1970 / 1800))
        return hasher.finalize()
    }

    private func makeCanopyLibrary() -> CanopyFoodLibrary {
        func key(_ name: String) -> String { name.lowercased() }

        // Past entries, newest first, so the latest amount of each food is the one offered.
        var days = dailyEntryArchive
        days[todayDayIdentifier] = entries
        let history = days.values.flatMap { $0 }.sorted { $0.createdAt > $1.createdAt }
        let byName = Dictionary(grouping: history) { key($0.name) }

        /// Fills in the amounts eaten before, when they were logged in the same unit.
        func withHistory(_ food: CanopyFood) -> CanopyFood {
            var food = food
            let unit = CanopyUnit(food.servingUnit).label(for: 2)
            var amounts: [Double] = []
            for entry in (byName[key(food.name)] ?? []).prefix(30) {
                let amount = entry.loggedRecipe?.servingAmount ?? entry.servingAmount
                let entryUnit = entry.loggedRecipe?.servingUnit ?? entry.servingUnit
                guard let amount, amount > 0, let entryUnit, CanopyUnit(entryUnit).label(for: 2) == unit else { continue }
                // Skip entries whose calories don't fit this food, such as an older version of it.
                let expected = food.calories * amount / food.servingAmount
                guard abs(Double(entry.calories) - expected) <= max(expected * 0.25, 15) else { continue }
                if !amounts.contains(where: { abs($0 - amount) < 0.01 }) { amounts.append(amount) }
            }
            if let last = amounts.first { food.usualAmount = last }
            food.recentAmounts = Array(amounts.prefix(4))
            return food
        }

        var dated: [(food: CanopyFood, date: Date)] = []
        var foodByName: [String: CanopyFood] = [:]
        func add(_ food: CanopyFood, _ date: Date) {
            let food = withHistory(food)
            dated.append((food, date))
            if foodByName[key(food.name)] == nil { foodByName[key(food.name)] = food }
        }
        func lastUse(_ name: String, _ date: Date) -> Date { max(date, byName[key(name)]?.first?.createdAt ?? .distantPast) }

        for recipe in recipes {
            add(CanopyFood(recipe), lastUse(recipe.name, recipe.lastUsedAt))
        }
        for item in quickAddFoods {
            add(CanopyFood(item), lastUse(item.name, item.lastUsedAt))
        }
        for (name, logged) in byName where foodByName[name] == nil {
            guard let entry = logged.first else { continue }
            add(CanopyFood(entry, id: "logged-\(name)"), entry.createdAt)
        }

        var library = CanopyFoodLibrary()
        library.foods = dated.sorted { $0.date > $1.date }.map(\.food)
        let now = Date()
        let ranked = CanopyFoodSuggestions.rankedNames(
            now: now,
            calendar: centralCalendar,
            currentMeal: genericMealGroup(for: now),
            entriesByDay: Dictionary(days.compactMap { id, entries in
                date(fromCentralDayIdentifier: id).map { (centralCalendar.startOfDay(for: $0), entries) }
            }, uniquingKeysWith: +),
            less: .load(),
            kind: CanopyFoodKinds.kind(of:)
        )
        library.suggestions = ranked.mapValues { names in names.compactMap { foodByName[$0] } }
        var seen = Set<String>()
        for entry in history {
            let name = key(entry.name)
            guard seen.insert(name).inserted, let food = foodByName[name] else { continue }
            library.recent.append(food)
            if library.recent.count == 20 { break }
        }
        return library
    }

    private func canopySwaps(for ingredient: RecipeIngredient, in recipe: Recipe, library: CanopyFoodLibrary) -> CanopySwaps {
        var days = dailyEntryArchive
        days[todayDayIdentifier] = entries
        let logged = days.values.flatMap { $0 }.filter { $0.loggedRecipe != nil }.sorted { $0.createdAt > $1.createdAt }
        return CanopySwaps(for: ingredient, in: recipe, versions: logged.compactMap(\.loggedRecipe) + recipes, foods: library.foods)
    }

    var canopySources: CanopyFoodSources {
        CanopyFoodSources(
            library: makeCanopyLibrary,
            swaps: canopySwaps,
            savedRecipe: { recipe in recipes.first { recipe.isPortion(of: $0) } },
            lookUpBarcode: { code in
                let product = try await openFoodFactsService.fetchProduct(for: code)
                return CanopyFood(
                    name: product.name,
                    source: product.brand,
                    calories: product.calories,
                    nutrients: product.nutrientValues,
                    servingAmount: product.servingAmount,
                    servingUnit: product.servingUnit,
                    origin: .packaged
                )
            },
            estimateText: { text in
                let result = try await AITextMealService().analyze(
                    mealText: text,
                    portionMeasurementPreference: aiPortionMeasurementPreference
                )
                return result.items.map {
                    canopyEstimate(
                        name: $0.name, brand: $0.brand, servingAmount: $0.servingAmount, servingUnit: $0.servingUnit,
                        servingItemsCount: $0.servingItemsCount, estimatedServings: $0.estimatedServings,
                        estimatedItemCount: $0.estimatedItemCount, calories: $0.calories, protein: $0.protein, nutrients: $0.nutrients
                    )
                }
            },
            estimatePhotos: { images in
                let result = try await AIFoodPhotoService().analyze(
                    imagesData: images,
                    portionMeasurementPreference: aiPortionMeasurementPreference
                )
                return result.items.map {
                    var amount = $0.servingAmount, unit = $0.servingUnit
                    if result.mode == .nutritionLabel {
                        (amount, unit) = { ($0.amount, $0.unit) }(normalizedNutritionLabelServingAmountAndUnit(amount: amount, unit: unit))
                    }
                    return canopyEstimate(
                        name: $0.name, brand: nil, servingAmount: amount, servingUnit: unit,
                        servingItemsCount: $0.servingItemsCount, estimatedServings: $0.estimatedServings,
                        estimatedItemCount: $0.estimatedItemCount, calories: $0.calories, protein: $0.protein, nutrients: $0.nutrients
                    )
                }
            }
        )
    }

    private func canopyEstimate(
        name: String, brand: String?, servingAmount: Double, servingUnit: String, servingItemsCount: Double?,
        estimatedServings: Double, estimatedItemCount: Double?, calories: Int, protein: Int, nutrients: [String: Int]
    ) -> CanopyPortion {
        let serving = normalizedCountServingForAIItem(
            name: name, servingAmount: servingAmount, servingUnit: servingUnit, servingItemsCount: servingItemsCount,
            estimatedServings: estimatedServings, estimatedItemCount: estimatedItemCount
        )
        var values = NutrientCatalog.acceptedImportedNutrientValues(nutrients)
        let total = max(calories, values.removeValue(forKey: "calories") ?? 0)
        if protein > 0, values["g_protein"] == nil { values["g_protein"] = protein }
        let servings = normalizedEstimatedServingsForCountItems(
            name: name, servingAmount: serving.servingAmount, servingUnit: serving.servingUnit, estimatedServings: serving.estimatedServings
        )
        return CanopyPortion(CanopyFood(
            name: name,
            source: brand,
            calories: total,
            nutrients: values,
            servingAmount: serving.servingAmount,
            servingUnit: serving.servingUnit,
            usualAmount: max(serving.consumedItemCount ?? serving.servingAmount * servings, 0.01),
            origin: .estimate
        ))
    }

    /// The AI review keeps amounts in ounces or counts; the food screens use each food's own unit.
    func canopyPortions(_ items: [MenuItem], oz: [String: Double], baseOz: [String: Double]) -> [CanopyPortion] {
        items.compactMap { item in
            guard let eaten = oz[item.id], eaten > 0 else { return nil }
            let base = item.isCountBased ? max(item.servingAmount, 1) : baseOz[item.id] ?? item.servingOzForPortions
            let serving = item.isCountBased ? max(item.servingAmount, 1) : max(item.servingAmount, 0.01)
            let amount = base > 0 ? eaten / base * serving : serving
            return CanopyPortion(CanopyFood(
                id: item.id,
                name: item.name,
                calories: item.calories,
                nutrients: item.nutrientValues,
                servingAmount: serving,
                servingUnit: item.servingUnit,
                usualAmount: max((amount * 100).rounded() / 100, 0.01),
                origin: .estimate
            ))
        }
    }

    // MARK: - Logging

    /// The one place Canopy turns a portion into a log entry, in the format both interfaces share.
    func canopyEntry(
        _ portion: CanopyPortion,
        meal: MealGroup,
        id: UUID = UUID(),
        date: Date,
        timeZoneOffset: Int?
    ) -> MealEntry {
        if let recipe = portion.recipe {
            return canopyRecipeEntry(recipe, meal: meal, id: id, date: date, timeZoneOffset: timeZoneOffset)
        }
        let unit = portion.food.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let count = isCountBasedServingUnit(unit) ? inferredLoggedItemCount(from: portion.amount) : 1
        var entry = MealEntry(
            id: id,
            name: portion.food.name,
            calories: portion.calories,
            nutrientValues: portion.nutrients,
            loggedCount: count > 1 ? count : nil,
            servingAmount: portion.amount,
            servingUnit: unit.isEmpty ? "serving" : unit,
            createdAt: date,
            mealGroup: meal,
            timeZoneOffset: timeZoneOffset,
            exactNutrition: portion.exactNutrition
        )
        entry.estimatedNutrients = portion.food.estimatedNutrients
        return entry
    }

    private func canopyRecipeEntry(_ recipe: Recipe, meal: MealGroup, id: UUID = UUID(), date: Date, timeZoneOffset: Int?) -> MealEntry {
        MealEntry(
            id: id,
            name: recipe.name,
            calories: recipe.totalCalories,
            nutrientValues: recipe.totalNutrients,
            loggedRecipe: recipe,
            createdAt: date,
            mealGroup: meal,
            timeZoneOffset: timeZoneOffset
        )
    }

    private func canopyLogMoment(on day: String, meal: MealGroup) -> (time: Date, offset: Int?) {
        let time = canopyLogTime(on: day, meal: meal)
        // Food added to a past day can share another entry's time, so it shares its time zone too.
        if day != todayDayIdentifier, let shared = entries(forDayIdentifier: day).first(where: { $0.createdAt == time }) {
            return (time, shared.timeZoneOffset)
        }
        return (time, centralCalendar.timeZone.secondsFromGMT(for: time))
    }

    /// Logs to today unless a past day is given.
    func logCanopyFoods(_ portions: [CanopyPortion], to meal: MealGroup, on day: String? = nil, saying text: String? = nil) {
        guard !portions.isEmpty else { return }
        let day = day ?? todayDayIdentifier
        let (time, offset) = canopyLogMoment(on: day, meal: meal)
        let added = portions.map { canopyEntry($0, meal: meal, date: time, timeZoneOffset: offset) }
        addCanopyEntries(added, on: day)
        markQuickAddFoodsRecentlyUsed(ids: Set(portions.compactMap {
            if case let .saved(id) = $0.food.origin { id } else { nil }
        }))
        confirmCanopyLog(added.count, on: day, saying: text) { removeCanopyEntries(Set(added.map(\.id))) }
    }

    /// - Parameter saved: The saved recipe with the same changes, when it should change too.
    private func logCanopyRecipe(_ recipe: Recipe, to meal: MealGroup, saving saved: Recipe? = nil, on day: String? = nil) {
        let day = day ?? todayDayIdentifier
        let (time, offset) = canopyLogMoment(on: day, meal: meal)
        let entry = canopyRecipeEntry(recipe, meal: meal, date: time, timeZoneOffset: offset)
        addCanopyEntries([entry], on: day)
        var before: Recipe?
        if let saved, let index = recipes.firstIndex(where: { $0.id == saved.id }) {
            before = recipes[index]
            recipes[index] = saved
        }
        confirmCanopyLog(1, on: day) {
            removeCanopyEntries([entry.id])
            // Unless it was edited again since.
            if let before, let saved, let index = recipes.firstIndex(where: { $0 == saved }) { recipes[index] = before }
        }
    }

    func saveCanopyFood(_ portion: CanopyPortion) {
        addMenuItemToQuickAdd(canopySavedFood(portion))
    }

    private func canopySavedFood(_ portion: CanopyPortion, replacing old: QuickAddFood? = nil) -> QuickAddFood {
        QuickAddFood(
            id: old?.id ?? UUID(),
            name: portion.food.name,
            calories: portion.calories,
            nutrientValues: portion.nutrients,
            servingAmount: portion.amount,
            servingUnit: portion.food.servingUnit,
            createdAt: old?.createdAt ?? Date(),
            lastUsedAt: old?.lastUsedAt
        )
    }

    // MARK: - Screens

    @ViewBuilder
    func canopyAddScreen(_ destination: AddDestination) -> some View {
        if destination == .barcode {
            CanopyBarcodeScreen(
                isLookingUp: isBarcodeLookupInFlight,
                didScan: hasScannedBarcodeInCurrentSheet,
                failure: barcodeLookupError,
                onRetry: {
                    barcodeLookupError = nil
                    hasScannedBarcodeInCurrentSheet = false
                },
                onEnterManually: { canopy.sheet = .manual }
            ) { code in
                Task { await handleScannedBarcode(code) }
            }
            .onDisappear(perform: cancelBarcodeLookup)
        }
    }

    @ViewBuilder
    func canopySheet(_ sheet: CanopyState.Sheet) -> some View {
        let meal = genericMealGroup(for: Date())
        CanopySheet {
            switch sheet {
            case .manual:
                CanopyFoodEditor(
                    title: "Enter manually",
                    portion: CanopyPortion(CanopyFood(name: "", calories: 0, nutrients: [:], servingAmount: 1, servingUnit: "serving", origin: .logged(nil))),
                    meal: meal,
                    action: .log,
                    nutrients: activeNutrients,
                    amountScales: false,
                    onSaveFood: saveCanopyFood
                ) { portion, meal in
                    var portion = portion
                    if portion.food.name.trimmingCharacters(in: .whitespaces).isEmpty { portion.food.name = "Manual Entry" }
                    logCanopyFoods([portion], to: meal ?? .snack)
                }
            case let .review(food):
                CanopyFoodEditor(
                    title: "Food details",
                    portion: CanopyPortion(food),
                    meal: meal,
                    action: .log,
                    nutrients: activeNutrients,
                    onSaveFood: canopySaveAction(for: food)
                ) { portion, meal in logCanopyFoods([portion], to: meal ?? .snack) }
            case let .savedFood(saved):
                CanopyFoodEditor(
                    title: saved == nil ? "New saved food" : "Edit saved food",
                    portion: CanopyPortion(saved.map { CanopyFood($0) }
                        ?? CanopyFood(name: "", calories: 0, nutrients: [:], servingAmount: 1, servingUnit: "serving", origin: .estimate)),
                    meal: nil,
                    action: .saveFood,
                    nutrients: activeNutrients,
                    amountScales: false,
                    onDelete: saved.map { saved in { deleteCanopySavedFood(saved) } }
                ) { portion, _ in
                    let food = canopySavedFood(portion, replacing: saved)
                    if let index = quickAddFoods.firstIndex(where: { $0.id == food.id }) {
                        canopy.recipeFix = CanopyRecipeFix(from: quickAddFoods[index], to: food, in: recipes)
                        quickAddFoods[index] = food
                    } else {
                        quickAddFoods.insert(food, at: 0)
                    }
                    showQuickAddSaveConfirmation()
                }
            case let .recipe(recipe):
                canopyRecipeEditor(recipe, meal: meal, onDelete: recipe.map { recipe in { deleteCanopyRecipe(recipe) } })
            case let .newRecipe(recipe):
                canopyRecipeEditor(recipe, meal: meal, isNew: true, onDelete: nil)
            case let .importRecipe(request):
                RecipeImportView(request: request, load: importedRecipe) { recipe in
                    canopyRecipeEditor(recipe, meal: meal, isNew: true, onDelete: nil) { finishRecipeImport(request) }
                }
            case let .logRecipe(recipe):
                CanopyRecipeView(
                    mode: .log(recipe),
                    meal: meal,
                    nutrients: activeNutrients,
                    sources: canopySources,
                    savedRecipe: canopySources.savedRecipe(recipe),
                    // The page may be showing another amount, so edit the recipe as it was saved.
                    onEditSaved: recipes.first { $0.id == recipe.id }.map { saved in { canopy.sheet = .recipe(saved) } }
                ) { recipe, meal, saved in
                    logCanopyRecipe(recipe, to: meal, saving: saved)
                }
            case let .addToDay(day):
                CanopyFoodPicker(
                    title: "Add to \(canopyDayPhrase(day))",
                    purpose: .log(
                        canopyMissingMeal(on: day),
                        onLog: { logCanopyFoods($0, to: $1, on: day) },
                        onLogRecipe: { logCanopyRecipe($0, to: $1, saving: $2, on: day) },
                        onSaveRecipe: saveCanopyRecipe
                    ),
                    nutrients: activeNutrients,
                    sources: canopySources
                )
            case let .logAgain(entry):
                // More of something from today belongs to the same meal; from another day, to the meal it's time for.
                CanopyLogAgainView(entry: entry, meal: canopyDay(of: entry.id) == todayDayIdentifier ? entry.mealGroup : meal) { portion, meal in
                    logCanopyFoods([portion], to: meal, saying: "Added to \(meal.title.lowercased())")
                    withAnimation(.snappy) { canopy.shownDay = nil }
                    selectedTab = .today
                }
            case let .exercise(exercise):
                CanopyExerciseView(
                    weightPounds: resolvedBMRProfile?.weightPounds ?? 170,
                    editing: exercise,
                    onDelete: { deleteCanopyExercise(exercise) }
                ) { updateCanopyExercise(exercise, with: $0) }
            case let .fixRecipes(fix):
                CanopyRecipeFixView(fix: fix, nutrients: activeNutrients) { applyCanopyRecipeFix(fix) }
                    .canopyDetents(fix.changes.count > 3 ? [.medium, .large] : [.height(CGFloat(190 + fix.changes.count * 52)), .large])
            }
        }
    }

    private func canopyRecipeEditor(_ recipe: Recipe?, meal: MealGroup, isNew: Bool = false, onDelete: (() -> Void)?, onSaved: @escaping () -> Void = {}) -> some View {
        CanopyRecipeView(
            mode: .edit(recipe),
            isNew: isNew || recipe == nil,
            meal: meal,
            nutrients: activeNutrients,
            sources: canopySources,
            onDelete: onDelete
        ) { saved, _, _ in
            saveCanopyRecipe(saved)
            onSaved()
            canopy.addShelf = .recipes
            showQuickAddSaveConfirmation(isRecipe: true)
        }
    }

    private func saveCanopyRecipe(_ recipe: Recipe) {
        if let index = recipes.firstIndex(where: { $0.id == recipe.id }) {
            recipes[index] = recipe
        } else {
            recipes.insert(recipe, at: 0)
        }
    }

    func offerCanopyRecipeFix() {
        guard let fix = canopy.recipeFix else { return }
        canopy.recipeFix = nil
        canopy.sheet = .fixRecipes(fix)
    }

    private func applyCanopyRecipeFix(_ fix: CanopyRecipeFix) {
        /// Skips any recipe that was edited in between.
        func replace(_ pairs: [(from: Recipe, to: Recipe)]) {
            var updated = recipes
            for pair in pairs {
                if let index = updated.firstIndex(where: { $0 == pair.from }) { updated[index] = pair.to }
            }
            withAnimation(.snappy) { recipes = updated }
        }
        replace(fix.changes.map { ($0.old, $0.new) })
        Haptics.notification(.success)
        offerCanopyUndo(fix.changes.count == 1 ? "Updated \(fix.changes[0].new.name)" : "Updated \(fix.changes.count) recipes") {
            replace(fix.changes.map { ($0.new, $0.old) })
        }
    }

    private func canopySaveAction(for food: CanopyFood) -> ((CanopyPortion) -> Void)? {
        if case .saved = food.origin { return nil }
        return saveCanopyFood
    }

    /// Changes only how much of a logged food was eaten; its calories and nutrients follow.
    func changeCanopyAmount(of entry: MealEntry, to amount: Double) {
        updateCanopyEntry(canopyEntry(
            CanopyPortion(CanopyFood(entry), amount: amount),
            meal: entry.mealGroup, id: entry.id, date: entry.createdAt, timeZoneOffset: entry.timeZoneOffset
        ))
    }

    /// Nutrients to edit: the tracked ones.
    func canopyEditEntry(_ entry: MealEntry) -> some View {
        CanopySheet {
            if let recipe = entry.loggedRecipe {
                CanopyRecipeView(
                    mode: .entry(entry, recipe),
                    meal: entry.mealGroup,
                    nutrients: activeNutrients,
                    sources: canopySources,
                    onDelete: { deleteCanopyEntries([entry]) }
                ) { recipe, meal, _ in
                    updateCanopyEntry(canopyRecipeEntry(recipe, meal: meal, id: entry.id, date: entry.createdAt, timeZoneOffset: entry.timeZoneOffset))
                }
            } else {
                CanopyFoodEditor(
                    title: "Edit entry",
                    portion: CanopyPortion(CanopyFood(entry)),
                    meal: entry.mealGroup,
                    action: .saveEntry,
                    nutrients: activeNutrients,
                    onSaveFood: saveCanopyFood,
                    onDelete: { deleteCanopyEntries([entry]) }
                ) { portion, meal in
                    updateCanopyEntry(canopyEntry(portion, meal: meal ?? entry.mealGroup, id: entry.id, date: entry.createdAt, timeZoneOffset: entry.timeZoneOffset))
                }
            }
        }
    }

    /// A scanned barcode or nutrition label, before it is logged.
    func canopyFoodReview(_ item: FoodReviewItem) -> some View {
        let food = CanopyFood(
            name: item.name,
            source: item.subtitle,
            calories: item.calories,
            nutrients: item.nutrientValues,
            servingAmount: item.servingAmount,
            servingUnit: item.servingUnit,
            origin: item.quickAddID.map { .saved($0) } ?? .packaged
        )
        return CanopySheet {
            CanopyFoodEditor(
                title: "Food details",
                portion: CanopyPortion(food),
                meal: mealGroup(for: Date(), source: item.entrySource),
                action: .log,
                nutrients: activeNutrients,
                onSaveFood: canopySaveAction(for: food),
                onAddDetails: canAddDetailsToAIReview ? { text, portion in
                    // The corrected food may need the list instead, so it comes back through the status bar.
                    addDetailsToAIReview(text, foods: [portion.id: portion.draftItem])
                    foodReviewItem = nil
                } : nil
            ) { portion, meal in
                finishAIJobReview()
                logCanopyFoods([portion], to: meal ?? .snack)
                foodReviewItem = nil
            }
        }
    }

    func canopyEstimateReview(
        _ items: [MenuItem],
        oz: [String: Double],
        baseOz: [String: Double],
        meal: MealGroup,
        clear: @escaping () -> Void
    ) -> some View {
        CanopySheet(onClose: {
            cancelAIJobReview()
            clear()
        }) {
            CanopyEstimateView(
                portions: canopyPortions(items, oz: oz, baseOz: baseOz),
                meal: meal,
                nutrients: activeNutrients,
                isUpdating: isUpdatingAIReview,
                updateError: aiReviewError,
                onAddDetails: canAddDetailsToAIReview ? { text, portions in
                    addDetailsToAIReview(text, foods: Dictionary(portions.map { ($0.id, $0.draftItem) }) { $1 })
                } : nil,
                onSaveFood: saveCanopyFood
            ) { portions, meal in
                logCanopyFoods(portions, to: meal)
                finishAIJobReview()
                clear()
            }
        }
    }

    /// Several servings of the same food share a row on Today; this picks one to edit.
    func canopyEntryPicker(_ picker: FoodLogEntryPickerContext) -> some View {
        let ids = Set(picker.entries.map(\.id))
        let day = picker.entries.lazy.compactMap { canopyDay(of: $0.id) }.first
        let current = day.map(canopyEntries)?.filter { ids.contains($0.id) } ?? []
        return CanopySheet {
            CanopyScreen(title: picker.title) {
                CanopyFoodHeader(
                    calories: current.reduce(0) { $0 + $1.calories },
                    values: current.reduce(into: [:]) { $0.merge($1.nutrientValues, uniquingKeysWith: +) },
                    nutrients: activeNutrients
                )
            } rows: {
                CanopySectionTitle(title: canopyTimesLogged(current.count))
                ForEach(current) { entry in
                    Button {
                        foodLogEntryPickerContext = nil
                        Task {
                            // The root shows one sheet at a time.
                            try? await Task.sleep(for: .milliseconds(450))
                            editingEntry = entry
                        }
                    } label: {
                        CanopyRow(
                            title: entry.servingAmount.map { CanopyUnit(entry.servingUnit ?? "serving").text($0) } ?? "1 serving",
                            subtitle: entry.createdAt.formatted(date: .omitted, time: .shortened),
                            value: entry.calories.formatted(),
                            showsChevron: true
                        )
                    }
                    .canopyTap(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            deleteCanopyEntries([entry])
                            if current.count == 1 { foodLogEntryPickerContext = nil }
                        }
                        .tint(.red)
                    }
                }
            }
        }
        // Deleting happens in this sheet, which would cover the undo behind it.
        .overlay(alignment: .bottom) { canopyToast.padding(.bottom, 24) }
    }
}
