// Calorie Tracker 2026

import SwiftUI
import UIKit

extension ContentView {

    func presentMenu(for venue: DiningVenue) {
        let shouldLoadMenu = prepareMenuDestination(for: venue)
        isMenuSheetPresented = true

        if shouldLoadMenu {
            Task {
                await loadMenuFromFirebase(for: selectedMenuVenue)
            }
        }
    }

    @discardableResult
    func prepareMenuDestination(for venue: DiningVenue) -> Bool {
        let initialMenuType = menuService.currentMenuType()
        let resolvedVenue = preferredMenuVenue(startingFrom: venue, menuType: initialMenuType)
        let resolvedMenuType = preferredMenuType(startingFrom: initialMenuType, for: resolvedVenue)
        selectedMenuVenue = resolvedVenue
        selectedMenuType = resolvedMenuType
        let signature = menuService.currentMenuSignature(for: resolvedVenue, menuType: resolvedMenuType)
        let shouldLoadMenu = menu(for: resolvedVenue, menuType: resolvedMenuType).lines.isEmpty
            || menuSignature(for: resolvedVenue, menuType: resolvedMenuType) != signature
            || menuLoadErrorsByVenue[resolvedVenue]?[resolvedMenuType] != nil

        if menuSignature(for: resolvedVenue, menuType: resolvedMenuType) != signature {
            setMenu(.empty, for: resolvedVenue, menuType: resolvedMenuType)
            setMenuError(nil, for: resolvedVenue, menuType: resolvedMenuType)
        }

        isMenuLoading = shouldLoadMenu
        return shouldLoadMenu
    }

    func switchMenuToVenue(_ venue: DiningVenue) {
        guard venue != selectedMenuVenue else { return }
        selectedMenuVenue = venue
        let currentMenuType = menuService.currentMenuType()
        let resolvedMenuType = preferredMenuType(startingFrom: currentMenuType, for: venue)
        selectedMenuType = resolvedMenuType
        let signature = menuService.currentMenuSignature(for: venue, menuType: resolvedMenuType)
        let shouldLoadMenu = menu(for: venue, menuType: resolvedMenuType).lines.isEmpty
            || menuSignature(for: venue, menuType: resolvedMenuType) != signature
            || menuLoadErrorsByVenue[venue]?[resolvedMenuType] != nil

        if menuSignature(for: venue, menuType: resolvedMenuType) != signature {
            setMenu(.empty, for: venue, menuType: resolvedMenuType)
            setMenuError(nil, for: venue, menuType: resolvedMenuType)
        }

        isMenuLoading = shouldLoadMenu

        if shouldLoadMenu {
            Task {
                await loadMenuFromFirebase(for: venue, menuType: resolvedMenuType)
            }
        }
    }

    func switchMenuToMealType(_ menuType: NutrisliceMenuService.MenuType) {
        let resolvedVenue = preferredMenuVenue(startingFrom: selectedMenuVenue, menuType: menuType)
        let resolvedMenuType = preferredMenuType(startingFrom: menuType, for: resolvedVenue)
        selectedMenuVenue = resolvedVenue
        selectedMenuType = resolvedMenuType

        let signature = menuService.currentMenuSignature(for: resolvedVenue, menuType: resolvedMenuType)
        let shouldLoadMenu = menu(for: resolvedVenue, menuType: resolvedMenuType).lines.isEmpty
            || menuSignature(for: resolvedVenue, menuType: resolvedMenuType) != signature
            || menuLoadErrorsByVenue[resolvedVenue]?[resolvedMenuType] != nil

        if menuSignature(for: resolvedVenue, menuType: resolvedMenuType) != signature {
            setMenu(.empty, for: resolvedVenue, menuType: resolvedMenuType)
            setMenuError(nil, for: resolvedVenue, menuType: resolvedMenuType)
        }

        isMenuLoading = shouldLoadMenu

        if shouldLoadMenu {
            Task {
                await loadMenuFromFirebase(for: resolvedVenue, menuType: resolvedMenuType)
            }
        }
    }

    @MainActor
    func loadMenuFromFirebase(
        for venue: DiningVenue? = nil,
        menuType: NutrisliceMenuService.MenuType? = nil,
        showLoadingIndicator: Bool = true
    ) async {
        let venue = venue ?? selectedMenuVenue
        let menuType = menuType ?? selectedMenuType
        let shouldDriveLoadingIndicator = showLoadingIndicator && venue == selectedMenuVenue && menuType == selectedMenuType
        if shouldDriveLoadingIndicator {
            isMenuLoading = true
        }
        setMenuError(nil, for: venue, menuType: menuType)
        do {
            let menu = try await menuService.fetchTodayMenu(for: venue, menuType: menuType)
            setMenu(menu, for: venue, menuType: menuType)
            setMenuSignature(menuService.currentMenuSignature(for: venue, menuType: menuType), for: venue, menuType: menuType)
            setMenuQuantities([:], for: venue, menuType: menuType)
            setMenuMultipliers([:], for: venue, menuType: menuType)
            saveVenueMenus()
        } catch {
            if let nutrisliceError = error as? NutrisliceMenuError {
                switch nutrisliceError {
                case .noMenuAvailable, .unavailableAtThisTime:
                    setMenu(.empty, for: venue, menuType: menuType)
                    setMenuError(nil, for: venue, menuType: menuType)
                default:
                    setMenuError(nutrisliceError.errorDescription ?? nutrisliceError.localizedDescription, for: venue, menuType: menuType)
                    setMenu(.empty, for: venue, menuType: menuType)
                }
            } else {
                setMenuError((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, for: venue, menuType: menuType)
                setMenu(.empty, for: venue, menuType: menuType)
            }
            setMenu(.empty, for: venue, menuType: menuType)
            setMenuQuantities([:], for: venue, menuType: menuType)
            setMenuMultipliers([:], for: venue, menuType: menuType)
        }
        saveVenueMenus()
        if shouldDriveLoadingIndicator {
            isMenuLoading = false
        }
    }

    @MainActor
    func preloadMenuForNutrientDiscovery() async {
        let combos = DiningVenue.allCases.flatMap { venue in
            menuService.allMenuTypes
                .filter { venue.supportedMenuTypes.contains($0) }
                .map { (venue, $0) }
        }

        for (venue, menuType) in combos {
            let currentSignature = menuService.currentMenuSignature(for: venue, menuType: menuType)
            let existingMenu = menu(for: venue, menuType: menuType)
            let lastSignature = menuSignature(for: venue, menuType: menuType)
            guard existingMenu.lines.isEmpty || lastSignature != currentSignature else {
                continue
            }

            await loadMenuFromFirebase(for: venue, menuType: menuType, showLoadingIndicator: false)
        }
    }

    func applyCentralTimeTransitions(forceMenuReload: Bool) {
        let currentCentralDay = menuService.currentCentralDayIdentifier()

        if lastCentralDayIdentifier.isEmpty {
            lastCentralDayIdentifier = currentCentralDay
            if dailyEntryArchive[currentCentralDay] == nil {
                dailyEntryArchive[currentCentralDay] = normalizedEntries(entries)
            }
            dailyExerciseArchive[currentCentralDay] = exercises
            saveDailyEntryArchive()
            saveDailyExerciseArchive()
            saveDailyCalorieGoalArchive()
            saveDailyBurnedCalorieArchive()
            saveDailyGoalTypeArchive()
        }

        if lastCentralDayIdentifier != currentCentralDay {
            // When the app crosses midnight while running, `entries` and `exercises` still contain
            // the previous day's data and should be archived under `lastCentralDayIdentifier`.
            // On a cold start the next day, however, we load today's (empty) entries before
            // calling this method. In that case we *must not* overwrite a non-empty archive
            // for the previous day with an empty array.
            // Food and exercise logged after midnight but before this ran belong to the new day.
            let newDayEntries = entries.filter { centralDayIdentifier(for: $0.createdAt) == currentCentralDay }
            let newDayExercises = exercises.filter { centralDayIdentifier(for: $0.createdAt) == currentCentralDay }
            let currentDayEntryIDs = Set((newDayEntries + entries(forDayIdentifier: currentCentralDay)).map(\.id))
            let currentDayExerciseIDs = Set((newDayExercises + exercises(forDayIdentifier: currentCentralDay)).map(\.id))
            let lastDayEntries = entries.filter { !currentDayEntryIDs.contains($0.id) }
            let lastDayExercises = exercises.filter { !currentDayExerciseIDs.contains($0.id) }

            let existingLastEntries = dailyEntryArchive[lastCentralDayIdentifier] ?? []
            if !(lastDayEntries.isEmpty && !existingLastEntries.isEmpty) {
                dailyEntryArchive[lastCentralDayIdentifier] = normalizedEntries(lastDayEntries)
            }

            let existingLastExercises = dailyExerciseArchive[lastCentralDayIdentifier] ?? []
            if !(lastDayExercises.isEmpty && !existingLastExercises.isEmpty) {
                dailyExerciseArchive[lastCentralDayIdentifier] = lastDayExercises
            }

            // Burned first: once a goal is archived, a missing burned value falls back to that goal.
            if dailyBurnedCalorieArchive[lastCentralDayIdentifier] == nil,
               dailyCalorieGoalArchive[lastCentralDayIdentifier] == nil {
                // Health was never read that day: resting burn is the best estimate available.
                dailyBurnedCalorieArchive[lastCentralDayIdentifier] = caloriePlanningMode == .weightGoal
                    ? resolvedAdaptiveTDEECalories
                    : restingBurnedCalories
            }
            dailyBurnedCalorieArchive[lastCentralDayIdentifier] = burnedCaloriesForDay(lastCentralDayIdentifier)
            dailyCalorieGoalArchive[lastCentralDayIdentifier] = calorieGoalForDay(lastCentralDayIdentifier)
            // A weight plan has its own direction, apart from the calorie goal setting.
            dailyGoalTypeArchive[lastCentralDayIdentifier] = goalTypeForDay(
                caloriePlanningMode == .weightGoal ? currentCentralDay : lastCentralDayIdentifier
            ).rawValue
            // Traveling west can move the date back; that day isn't finished, so don't balance it.
            if lastCentralDayIdentifier < currentCentralDay {
                reconcileAdjustmentDay(lastCentralDayIdentifier)
                applyCalorieBalanceForCompletedDay(lastCentralDayIdentifier)
            }
            lastCentralDayIdentifier = currentCentralDay
            let savedEntries = entries(forDayIdentifier: currentCentralDay)
            let savedExercises = exercises(forDayIdentifier: currentCentralDay)
            entries = savedEntries + newDayEntries.filter { entry in !savedEntries.contains { $0.id == entry.id } }
            exercises = savedExercises + newDayExercises.filter { entry in !savedExercises.contains { $0.id == entry.id } }
            dailyEntryArchive[currentCentralDay] = normalizedEntries(entries)
            dailyExerciseArchive[currentCentralDay] = exercises
            saveEntries()
            saveDailyEntryArchive()
            saveDailyExerciseArchive()
            saveDailyCalorieGoalArchive()
            saveDailyBurnedCalorieArchive()
            saveDailyGoalTypeArchive()
            selectedMenuItemQuantitiesByVenue = [:]
            selectedMenuItemMultipliersByVenue = [:]
            venueMenus = [:]
            lastLoadedMenuSignatureByVenue = [:]
            menuLoadErrorsByVenue = [:]
            selectedMenuType = menuService.currentMenuType()
            saveVenueMenus()
            syncHistorySelection(preferToday: true)
            refreshLearnedBurn()
            // Push a zeroed snapshot immediately so the widget doesn't carry
            // yesterday's stale consumed/burned values into the new day.
            syncWidgetSnapshot(force: true)
        }

        if forceMenuReload {
            venueMenus = [:]
            lastLoadedMenuSignatureByVenue = [:]
            menuLoadErrorsByVenue = [:]
            saveVenueMenus()
            Task {
                await preloadMenuForNutrientDiscovery()
            }
        }
    }

    func addSelectedMenuItems() {
        var itemByID: [String: MenuItem] = [:]
        for item in currentMenu.lines.flatMap(\.items) {
            if itemByID[item.id] == nil {
                itemByID[item.id] = item
            }
        }

        var expandedSelections: [MealEntry] = []
        let now = Date()

        let quantities = menuQuantities(for: selectedMenuVenue, menuType: selectedMenuType)
        let multipliers = menuMultipliers(for: selectedMenuVenue, menuType: selectedMenuType)
        for (id, quantity) in quantities {
            guard let item = itemByID[id], quantity > 0 else { continue }
            let multiplier = multipliers[id] ?? 1.0
            var scaledNutrients: [String: Int] = [:]
            for (key, value) in item.nutrientValues {
                scaledNutrients[key] = Int((Double(value) * multiplier).rounded())
            }
            let scaledCalories = scaledNutrients["calories"] ?? Int((Double(item.calories) * multiplier).rounded())

            for _ in 0..<quantity {
                expandedSelections.append(
                    MealEntry(
                        id: UUID(),
                        name: item.name,
                        calories: scaledCalories,
                        nutrientValues: scaledNutrients,
                        loggedCount: item.isCountBased ? inferredLoggedItemCount(from: item.servingAmount) : nil,
                        servingAmount: item.servingAmount,
                        servingUnit: item.servingUnit,
                        createdAt: now,
                        mealGroup: mealGroup(for: selectedMenuType)
                    )
                )
            }
        }

        guard !expandedSelections.isEmpty else {
            Haptics.notification(.warning)
            return
        }

        withAnimation(.easeInOut(duration: 0.25)) {
            entries.append(contentsOf: expandedSelections)
        }
        Haptics.notification(.success)

        setMenuQuantities([:], for: selectedMenuVenue, menuType: selectedMenuType)
        setMenuMultipliers([:], for: selectedMenuVenue, menuType: selectedMenuType)
        isMenuSheetPresented = false
        showAddConfirmation()
    }

    var aiPortionMeasurementPreference: AIPortionMeasurementPreference {
        AIPortionMeasurementPreference(rawValue: aiPortionMeasurementPreferenceRaw) ?? .preferWeight
    }

    func isAmbiguousAIServingUnit(_ unit: String) -> Bool {
        let normalized = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty
            || normalized == "serving"
            || normalized == "servings"
            || normalized == "each"
            || normalized == "ea"
            || normalized == "item"
            || normalized == "items"
            || normalized == "portion"
            || normalized == "portions"
    }

    func isLikelyCountServingUnit(name: String, unit: String) -> Bool {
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

    struct AICountServingNormalization {
        let servingAmount: Double
        let servingUnit: String
        let estimatedServings: Double
        let consumedItemCount: Double?
    }

    func inferredCountUnitFromName(_ name: String) -> String? {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedName.contains("nugget") { return "nuggets" }
        if normalizedName.contains("quesadilla") { return "quesadillas" }
        if normalizedName.contains("sandwich") { return "sandwiches" }
        if normalizedName.contains("burger") { return "burgers" }
        if normalizedName.contains("taco") { return "tacos" }
        if normalizedName.contains("burrito") { return "burritos" }
        if normalizedName.contains("wrap") { return "wraps" }
        if normalizedName.contains("slice") { return "slices" }
        if normalizedName.contains("cookie") { return "cookies" }
        if normalizedName.contains("chip") || normalizedName.contains("chips") { return "chips" }
        return nil
    }

    func normalizedCountServingForAIItem(
        name: String,
        servingAmount: Double,
        servingUnit: String,
        servingItemsCount: Double?,
        estimatedServings: Double,
        estimatedItemCount: Double?
    ) -> AICountServingNormalization {
        let safeServingAmount = max(servingAmount, 1)
        let safeEstimatedServings = max(min(estimatedServings, 100), 0.01)
        let safeServingItemsCount = (servingItemsCount ?? 0) > 0 ? servingItemsCount : nil
        let safeEstimatedItemCount = (estimatedItemCount ?? 0) > 0 ? estimatedItemCount : nil
        let likelyCountBased = isLikelyCountServingUnit(name: name, unit: servingUnit)

        guard likelyCountBased else {
            return AICountServingNormalization(
                servingAmount: safeServingAmount,
                servingUnit: servingUnit,
                estimatedServings: safeEstimatedServings,
                consumedItemCount: nil
            )
        }

        var normalizedServingAmount = safeServingItemsCount ?? safeServingAmount
        var normalizedServingUnit = servingUnit
        if isAmbiguousAIServingUnit(normalizedServingUnit), let inferredUnit = inferredCountUnitFromName(name) {
            normalizedServingUnit = inferredUnit
        }

        let consumedCount: Double
        if let explicitConsumedCount = safeEstimatedItemCount {
            consumedCount = explicitConsumedCount
        } else {
            consumedCount = max(normalizedServingAmount * safeEstimatedServings, 0.01)
        }

        if normalizedServingAmount <= 0 {
            normalizedServingAmount = 1
        }

        return AICountServingNormalization(
            servingAmount: normalizedServingAmount,
            servingUnit: normalizedServingUnit,
            estimatedServings: safeEstimatedServings,
            consumedItemCount: consumedCount
        )
    }

    func normalizedNutritionLabelServingAmountAndUnit(
        amount: Double,
        unit: String
    ) -> (amount: Double, unit: String) {
        let normalizedUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let safeAmount = max(amount, 0.01)
        let suspiciousHouseholdServing =
            (["cup", "cups"].contains(normalizedUnit) && safeAmount > 4)
            || (["tbsp", "tablespoon", "tablespoons"].contains(normalizedUnit) && safeAmount > 16)
            || (["tsp", "teaspoon", "teaspoons"].contains(normalizedUnit) && safeAmount > 48)

        guard suspiciousHouseholdServing else {
            return (safeAmount, normalizedUnit.isEmpty ? "serving" : normalizedUnit)
        }
        return (1, "serving")
    }

    func normalizedEstimatedServingsForCountItems(
        name: String,
        servingAmount: Double,
        servingUnit: String,
        estimatedServings: Double
    ) -> Double {
        let safeEstimated = max(min(estimatedServings, 100), 0.01)
        let safeServingAmount = max(servingAmount, 1)
        guard safeServingAmount > 1 else { return safeEstimated }
        guard isLikelyCountServingUnit(name: name, unit: servingUnit) else { return safeEstimated }

        // Guard against AI returning total piece count (e.g. 5 nuggets) as servings.
        let roundedEstimate = safeEstimated.rounded()
        let looksIntegerCount = abs(safeEstimated - roundedEstimate) <= 0.05
        if looksIntegerCount && safeEstimated + 0.05 >= safeServingAmount {
            return max(safeEstimated / safeServingAmount, 0.01)
        }
        return safeEstimated
    }

    func presentAITextPlateResults(_ results: [AITextMealAnalysisResult.Item]) {
        guard !results.isEmpty else { return }

        let normalizedItems = results.map {
            normalizedCountServingForAIItem(
                name: $0.name,
                servingAmount: $0.servingAmount,
                servingUnit: $0.servingUnit,
                servingItemsCount: $0.servingItemsCount,
                estimatedServings: $0.estimatedServings,
                estimatedItemCount: $0.estimatedItemCount
            )
        }

        let menuItems = zip(results.enumerated(), normalizedItems).map { pair -> MenuItem in
            let (indexedItem, normalized) = pair
            let (index, item) = indexedItem
            let cleanedNutrients = NutrientCatalog.acceptedImportedNutrientValues(item.nutrients)
            let calories = max(item.calories, cleanedNutrients["calories"] ?? 0)
            let protein = max(item.protein, cleanedNutrients["g_protein"] ?? 0)
            var nutrientValues = cleanedNutrients
            nutrientValues.removeValue(forKey: "calories")
            if protein > 0, nutrientValues["g_protein"] == nil {
                nutrientValues["g_protein"] = protein
            }
            return MenuItem(
                id: "ai-text-\(index)-\(UUID().uuidString)",
                name: item.name,
                calories: calories,
                nutrientValues: nutrientValues,
                servingAmount: normalized.servingAmount,
                servingUnit: normalized.servingUnit,
                calorieSource: MenuItem.CalorieSource.aiTextSource(from: item.sourceType)
            )
        }

        var ozById: [String: Double] = [:]
        var baseOzById: [String: Double] = [:]
        for ((menuItem, aiItem), normalized) in zip(zip(menuItems, results), normalizedItems) {
            let estimatedServings = normalizedEstimatedServingsForCountItems(
                name: aiItem.name,
                servingAmount: normalized.servingAmount,
                servingUnit: normalized.servingUnit,
                estimatedServings: normalized.estimatedServings
            )
            if menuItem.isCountBased {
                let consumedCount = normalized.consumedItemCount ?? max(normalized.servingAmount * estimatedServings, 0.01)
                ozById[menuItem.id] = max(consumedCount, 0.25)
            } else if isAmbiguousAIServingUnit(menuItem.servingUnit) {
                // For ambiguous AI units (serving/each/item), treat estimatedServings as direct serving count.
                baseOzById[menuItem.id] = 1.0
                ozById[menuItem.id] = max(estimatedServings, 0.01)
            } else {
                let baseOz = menuItem.servingOzForPortions
                baseOzById[menuItem.id] = baseOz
                ozById[menuItem.id] = max(baseOz * estimatedServings, 0.01)
            }
        }

        aiTextPlateItems = menuItems
        aiTextOzByItemId = ozById
        aiTextBaseOzByItemId = baseOzById
    }

    func presentAIChatPlateResults(_ result: SmartLogChatAnalysisResult) {
        guard !result.items.isEmpty else { return }

        let normalizedItems = result.items.map {
            normalizedCountServingForAIItem(
                name: $0.name,
                servingAmount: $0.servingAmount,
                servingUnit: $0.servingUnit,
                servingItemsCount: $0.servingItemsCount,
                estimatedServings: $0.estimatedServings,
                estimatedItemCount: $0.estimatedItemCount
            )
        }

        let menuItems = zip(result.items.enumerated(), normalizedItems).map { pair -> MenuItem in
            let (indexedItem, normalized) = pair
            let (index, item) = indexedItem
            let cleanedNutrients = NutrientCatalog.acceptedImportedNutrientValues(item.nutrients)
            let calories = max(item.calories, cleanedNutrients["calories"] ?? 0)
            let protein = max(item.protein, cleanedNutrients["g_protein"] ?? 0)
            var nutrientValues = cleanedNutrients
            nutrientValues.removeValue(forKey: "calories")
            if protein > 0, nutrientValues["g_protein"] == nil {
                nutrientValues["g_protein"] = protein
            }
            return MenuItem(
                id: "ai-chat-\(index)-\(UUID().uuidString)",
                name: item.name,
                calories: calories,
                nutrientValues: nutrientValues,
                servingAmount: normalized.servingAmount,
                servingUnit: normalized.servingUnit,
                calorieSource: item.sourceType.menuCalorieSource
            )
        }

        var ozById: [String: Double] = [:]
        var baseOzById: [String: Double] = [:]
        for ((menuItem, aiItem), normalized) in zip(zip(menuItems, result.items), normalizedItems) {
            let estimatedServings = normalizedEstimatedServingsForCountItems(
                name: aiItem.name,
                servingAmount: normalized.servingAmount,
                servingUnit: normalized.servingUnit,
                estimatedServings: normalized.estimatedServings
            )
            if menuItem.isCountBased {
                let consumedCount = normalized.consumedItemCount ?? max(normalized.servingAmount * estimatedServings, 0.01)
                ozById[menuItem.id] = max(consumedCount, 0.25)
            } else if isAmbiguousAIServingUnit(menuItem.servingUnit) {
                baseOzById[menuItem.id] = 1.0
                ozById[menuItem.id] = max(estimatedServings, 0.01)
            } else {
                let baseOz = menuItem.servingOzForPortions
                baseOzById[menuItem.id] = baseOz
                ozById[menuItem.id] = max(baseOz * estimatedServings, 0.01)
            }
        }

        aiChatPlateItems = menuItems
        aiChatOzByItemId = ozById
        aiChatBaseOzByItemId = baseOzById
    }

    @MainActor
    func handleAIFoodPhotoResult(_ result: AIFoodPhotoAnalysisResult) {
        func makeAIPhotoMenuItem(
            _ item: AIFoodPhotoAnalysisResult.Item,
            normalized: AICountServingNormalization,
            index: Int
        ) -> MenuItem {
            let cleanedNutrients = NutrientCatalog.acceptedImportedNutrientValues(item.nutrients)
            let calories = max(item.calories, cleanedNutrients["calories"] ?? 0)
            let protein = max(item.protein, cleanedNutrients["g_protein"] ?? 0)
            var nutrientValues = cleanedNutrients
            nutrientValues.removeValue(forKey: "calories")
            if protein > 0, nutrientValues["g_protein"] == nil {
                nutrientValues["g_protein"] = protein
            }
            return MenuItem(
                id: "ai-photo-\(index)-\(UUID().uuidString)",
                name: item.name,
                calories: calories,
                nutrientValues: nutrientValues,
                servingAmount: normalized.servingAmount,
                servingUnit: normalized.servingUnit,
                calorieSource: result.hasStatedMacros
                    ? .visibleMacros
                    : result.mode == .nutritionLabel
                    ? .nutritionLabel
                    : (item.sourceType == .real ? .web : .photoEstimate)
            )
        }

        if let recipe = result.recipe {
            openRecipeImport(RecipeImportRequest(recipe: recipe.recipe))
            return
        }

        // The label review sheet holds one food, so several labels go to the multi-item review instead.
        // So does a label with an amount eaten, and any correction to foods already open there.
        let isPlainLabel = result.items.count == 1
            && abs(result.items[0].estimatedServings - 1) < 0.001
            && aiPhotoItems == nil
        let reviewMode: AIFoodPhotoAnalysisResult.Mode = isPlainLabel ? result.mode : .foodPhoto
        switch reviewMode {
        case .recipe:
            return
        case .foodPhoto:
            guard let firstItem = result.items.first else { return }

            if result.items.count == 1 {
                let normalized = normalizedCountServingForAIItem(
                    name: firstItem.name,
                    servingAmount: firstItem.servingAmount,
                    servingUnit: firstItem.servingUnit,
                    servingItemsCount: firstItem.servingItemsCount,
                    estimatedServings: firstItem.estimatedServings,
                    estimatedItemCount: firstItem.estimatedItemCount
                )
                let menuItem = makeAIPhotoMenuItem(firstItem, normalized: normalized, index: 0)

                aiPhotoOzByItemId = [:]
                aiPhotoBaseOzByItemId = [:]
                let estimatedServings = normalizedEstimatedServingsForCountItems(
                    name: firstItem.name,
                    servingAmount: normalized.servingAmount,
                    servingUnit: normalized.servingUnit,
                    estimatedServings: normalized.estimatedServings
                )
                if menuItem.isCountBased {
                    let consumedCount = normalized.consumedItemCount ?? max(normalized.servingAmount * estimatedServings, 0.01)
                    aiPhotoOzByItemId[menuItem.id] = max(consumedCount, 0.25)
                } else if isAmbiguousAIServingUnit(menuItem.servingUnit) {
                    aiPhotoBaseOzByItemId[menuItem.id] = 1.0
                    aiPhotoOzByItemId[menuItem.id] = max(estimatedServings, 0.01)
                } else {
                    let baseOz = menuItem.servingOzForPortions
                    aiPhotoBaseOzByItemId[menuItem.id] = baseOz
                    aiPhotoOzByItemId[menuItem.id] = max(baseOz * estimatedServings, 0.01)
                }
                aiPhotoItems = [menuItem]
                return
            }

            let normalizedItems = result.items.map {
                normalizedCountServingForAIItem(
                    name: $0.name,
                    servingAmount: $0.servingAmount,
                    servingUnit: $0.servingUnit,
                    servingItemsCount: $0.servingItemsCount,
                    estimatedServings: $0.estimatedServings,
                    estimatedItemCount: $0.estimatedItemCount
                )
            }

            let menuItems = zip(result.items.enumerated(), normalizedItems).map { pair in
                let (indexedItem, normalized) = pair
                let (index, item) = indexedItem
                return makeAIPhotoMenuItem(item, normalized: normalized, index: index)
            }

            var ozById: [String: Double] = [:]
            var baseOzById: [String: Double] = [:]
            for ((menuItem, aiItem), normalized) in zip(zip(menuItems, result.items), normalizedItems) {
                let estimatedServings = normalizedEstimatedServingsForCountItems(
                    name: aiItem.name,
                    servingAmount: normalized.servingAmount,
                    servingUnit: normalized.servingUnit,
                    estimatedServings: normalized.estimatedServings
                )
                if menuItem.isCountBased {
                    let consumedCount = normalized.consumedItemCount ?? max(normalized.servingAmount * estimatedServings, 0.01)
                    ozById[menuItem.id] = max(consumedCount, 0.25)
                } else if isAmbiguousAIServingUnit(menuItem.servingUnit) {
                    baseOzById[menuItem.id] = 1.0
                    ozById[menuItem.id] = max(estimatedServings, 0.01)
                } else {
                    let baseOz = menuItem.servingOzForPortions
                    baseOzById[menuItem.id] = baseOz
                    ozById[menuItem.id] = max(baseOz * estimatedServings, 0.01)
                }
            }

            aiPhotoItems = menuItems
            aiPhotoOzByItemId = ozById
            aiPhotoBaseOzByItemId = baseOzById

        case .nutritionLabel:
            guard let item = result.items.first else { return }
            let serving = normalizedNutritionLabelServingAmountAndUnit(
                amount: item.servingAmount,
                unit: item.servingUnit
            )

            let nutrientValues = NutrientCatalog.acceptedImportedNutrientValues(item.nutrients)
            let displayedKeys = trackedNutrientKeys
                .map { $0.lowercased() }
                .filter { nutrientValues[$0] != nil }
            presentFoodReview(
                FoodReviewItem(
                    name: item.name,
                    subtitle: "AI nutrition label scan",
                    calories: item.calories,
                    nutrientValues: nutrientValues,
                    servingAmount: serving.amount,
                    servingUnit: serving.unit,
                    entrySource: .aiNutritionLabel,
                    displayedNutrientKeys: displayedKeys
                ),
                initialMultiplier: 1.0
            )
        }
    }

    func clearAIPhotoMultiItemState() {
        aiPhotoItems = nil
        aiPhotoOzByItemId = [:]
        aiPhotoBaseOzByItemId = [:]
    }

    func clearAITextPlateState() {
        aiTextPlateItems = nil
        aiTextOzByItemId = [:]
        aiTextBaseOzByItemId = [:]
    }

    func clearAIChatPlateState() {
        aiChatPlateItems = nil
        aiChatOzByItemId = [:]
        aiChatBaseOzByItemId = [:]
    }

    func addAIPhotoItemsWithPortions(_ pairs: [(item: MenuItem, oz: Double, baseOz: Double)]) {
        let now = Date()
        let mealGrp = genericMealGroup(for: now)
        let newEntries = pairs.map { pair -> MealEntry in
            let multiplier: Double
            if pair.item.isCountBased {
                let baseCount = max(pair.item.servingAmount, 1)
                multiplier = pair.oz / baseCount
            } else {
                multiplier = pair.baseOz > 0 ? (pair.oz / pair.baseOz) : 1.0
            }
            let scaledNutrients = pair.item.nutrientValues.mapValues { Int((Double($0) * multiplier).rounded()) }
            let scaledCalories = Int((Double(pair.item.calories) * multiplier).rounded())
            let loggedCount = pair.item.isCountBased ? inferredLoggedItemCount(from: pair.oz) : 1
            return MealEntry(
                id: UUID(),
                name: pair.item.name,
                calories: scaledCalories,
                nutrientValues: scaledNutrients,
                loggedCount: loggedCount > 1 ? loggedCount : nil,
                servingAmount: max(pair.oz, 0.01),
                servingUnit: pair.item.servingUnit,
                createdAt: now,
                mealGroup: mealGrp
            )
        }

        guard !newEntries.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            entries.append(contentsOf: newEntries)
        }
        showAddConfirmation()
    }

    func addAITextItemsWithPortions(_ pairs: [(item: MenuItem, oz: Double, baseOz: Double)]) {
        let now = Date()
        let mealGrp = genericMealGroup(for: now)
        let newEntries = pairs.map { pair -> MealEntry in
            let multiplier: Double
            if pair.item.isCountBased {
                let baseCount = max(pair.item.servingAmount, 1)
                multiplier = pair.oz / baseCount
            } else {
                multiplier = pair.baseOz > 0 ? (pair.oz / pair.baseOz) : 1.0
            }

            let scaledNutrients = pair.item.nutrientValues.mapValues { Int((Double($0) * multiplier).rounded()) }
            let scaledCalories = Int((Double(pair.item.calories) * multiplier).rounded())
            let loggedCount = pair.item.isCountBased ? inferredLoggedItemCount(from: pair.oz) : 1
            return MealEntry(
                id: UUID(),
                name: MealEntry.normalizedName(pair.item.name),
                calories: scaledCalories,
                nutrientValues: scaledNutrients,
                loggedCount: loggedCount > 1 ? loggedCount : nil,
                servingAmount: max(pair.oz, 0.01),
                servingUnit: pair.item.servingUnit,
                createdAt: now,
                mealGroup: mealGrp
            )
        }

        guard !newEntries.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            entries.append(contentsOf: newEntries)
        }
        Haptics.notification(.success)
        showAddConfirmation()
    }

    func addMenuItemsWithPortions(_ pairs: [(item: MenuItem, oz: Double, baseOz: Double)], mealGroup mealGrp: MealGroup) {
        let now = Date()
        var expandedSelections: [MealEntry] = []
        for (item, oz, baseOz) in pairs {
            let multiplier: Double
            if item.isCountBased {
                let baseCount = max(item.servingAmount, 1)
                multiplier = oz / baseCount
            } else {
                multiplier = baseOz > 0 ? (oz / baseOz) : 1.0
            }
            var scaledNutrients: [String: Int] = [:]
            for (key, value) in item.nutrientValues {
                scaledNutrients[key] = Int((Double(value) * multiplier).rounded())
            }
            let scaledCalories = Int((Double(item.calories) * multiplier).rounded())
            let loggedCount = item.isCountBased ? inferredLoggedItemCount(from: oz) : 1
            expandedSelections.append(
                MealEntry(
                    id: UUID(),
                    name: item.name,
                    calories: scaledCalories,
                    nutrientValues: scaledNutrients,
                    loggedCount: loggedCount > 1 ? loggedCount : nil,
                    servingAmount: max(oz, 0.01),
                    servingUnit: item.servingUnit,
                    createdAt: now,
                    mealGroup: mealGrp
                )
            )
        }
        guard !expandedSelections.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            entries.append(contentsOf: expandedSelections)
        }
        showAddConfirmation()
    }

    func addAIChatItemsWithPortions(_ pairs: [(item: MenuItem, oz: Double, baseOz: Double)]) {
        addAITextItemsWithPortions(pairs)
    }

    func preferredMenuType(
        startingFrom menuType: NutrisliceMenuService.MenuType,
        for venue: DiningVenue
    ) -> NutrisliceMenuService.MenuType {
        if venue.supportedMenuTypes.contains(menuType) {
            return menuType
        }

        return menuService.allMenuTypes.first(where: { venue.supportedMenuTypes.contains($0) }) ?? .lunch
    }

    func preferredMenuVenue(
        startingFrom venue: DiningVenue,
        menuType: NutrisliceMenuService.MenuType
    ) -> DiningVenue {
        if venue.supportedMenuTypes.contains(menuType) {
            return venue
        }

        if menuType == .breakfast {
            return .varsity
        }

        return DiningVenue.allCases.first(where: { $0.supportedMenuTypes.contains(menuType) }) ?? venue
    }


}
