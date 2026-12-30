import SwiftUI

/// Something just deleted, added or changed that can still be undone.
struct CanopyUndo: Identifiable {
    let id = UUID()
    let text: String
    var isAdded = false
    let restore: () -> Void
}

/// Changing what was logged, today or on a past day.
extension ContentView {

    // MARK: - Any day's food

    /// The day a logged food belongs to. It is looked up because midnight can pass while a sheet is open.
    func canopyDay(of id: UUID) -> String? {
        if isDayRolloverPending { applyCentralTimeTransitions(forceMenuReload: false) }
        if entries.contains(where: { $0.id == id }) { return todayDayIdentifier }
        return dailyEntryArchive.first { $0.value.contains { $0.id == id } }?.key
    }

    func canopyEntries(on day: String) -> [MealEntry] {
        day == todayDayIdentifier ? entries : entries(forDayIdentifier: day)
    }

    /// Today's list saves itself when it changes; a past day is saved here.
    private func changeCanopyFood(on day: String, _ change: (inout [MealEntry]) -> Void) {
        if isDayRolloverPending { applyCentralTimeTransitions(forceMenuReload: false) }
        let before = canopyEntries(on: day)
        var logged = before
        change(&logged)
        withAnimation(.snappy) {
            if day == todayDayIdentifier {
                entries = logged
            } else {
                dailyEntryArchive[day] = normalizedEntries(logged)
            }
        }
        guard day != todayDayIdentifier else { return }
        canopy.pastEdits += 1
        saveDailyEntryArchive()
        recordSyncChanges(from: before, to: logged, isSame: ==)
        recountCalorieBalance(afterChanging: day)
    }

    func addCanopyEntries(_ added: [MealEntry], on day: String) {
        changeCanopyFood(on: day) { $0 += added }
    }

    func updateCanopyEntry(_ updated: MealEntry) {
        guard let day = canopyDay(of: updated.id) else { return }
        let old = canopyEntries(on: day).first { $0.id == updated.id }
        replaceCanopyEntry(with: updated)
        editingEntry = nil
        Haptics.notification(.success)
        if let old, let text = updated.canopyChange(from: old) {
            offerCanopyUndo(text) { replaceCanopyEntry(with: old) }
        }
    }

    /// The day is looked up because midnight can pass first.
    private func replaceCanopyEntry(with entry: MealEntry) {
        guard let day = canopyDay(of: entry.id) else { return }
        changeCanopyFood(on: day) { logged in
            if let index = logged.firstIndex(where: { $0.id == entry.id }) { logged[index] = entry }
        }
    }

    /// Fills in a nutrient that foods didn't list. An amount for a food logged several times is shared by calories.
    func addCanopyNutrients(_ amounts: CanopyNutrientFiller.Amounts, _ nutrient: NutrientDefinition, isEstimate: Bool) {
        var changes: [UUID: [(ingredient: UUID?, amount: Int)]] = [:]
        for (food, amount) in amounts {
            var left = amount, calories = food.calories
            for (index, place) in food.places.enumerated() {
                let others = food.places.count - index
                let share = calories > 0 ? Int((Double(left) * Double(place.calories) / Double(calories)).rounded()) : left / others
                changes[place.entry, default: []].append((place.ingredient, share))
                left -= share
                calories -= place.calories
            }
        }
        // Midnight can pass while the sheet is open, so each day is looked up.
        let days = Dictionary(grouping: changes.keys) { canopyDay(of: $0) }
        for (day, ids) in days {
            guard let day else { continue }
            changeCanopyFood(on: day) { logged in
                for index in logged.indices where ids.contains(logged[index].id) {
                    for change in changes[logged[index].id] ?? [] {
                        logged[index] = logged[index].adding(change.amount, of: nutrient.key, isEstimate: isEstimate, to: change.ingredient)
                    }
                }
            }
        }
    }

    /// Takes back food just logged. It is looked up because midnight can pass first.
    func removeCanopyEntries(_ ids: Set<UUID>) {
        guard let day = ids.lazy.compactMap({ canopyDay(of: $0) }).first else { return }
        changeCanopyFood(on: day) { $0.removeAll { ids.contains($0.id) } }
    }

    func deleteCanopyEntries(_ deleted: [MealEntry]) {
        guard let first = deleted.first, let day = canopyDay(of: first.id) else { return }
        let ids = Set(deleted.map(\.id))
        let removed = canopyEntries(on: day).enumerated().filter { ids.contains($0.element.id) }
        changeCanopyFood(on: day) { $0.removeAll { ids.contains($0.id) } }
        Haptics.removal()
        offerCanopyUndo("Deleted \(first.name)") {
            changeCanopyFood(on: day) { $0.putBack(removed) }
        }
    }

    /// A time to file food under when it is logged to a past day: with the rest of that meal, or when
    /// the meal is usually eaten. Suggestions learn from these times, so "now" would teach them wrong.
    func canopyLogTime(on day: String, meal: MealGroup) -> Date {
        guard day != todayDayIdentifier, let date = date(fromCentralDayIdentifier: day) else { return Date() }
        if let logged = entries(forDayIdentifier: day).filter({ $0.mealGroup == meal }).map(\.createdAt).max() { return logged }
        let (hour, minute) = switch meal {
        case .breakfast: (8, 0)
        case .lunch: (12, 30)
        case .snack: (15, 30)
        case .dinner: (18, 30)
        }
        return centralCalendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
    }

    /// The first meal a past day is missing.
    func canopyMissingMeal(on day: String) -> MealGroup {
        let logged = Set(entries(forDayIdentifier: day).map(\.mealGroup))
        return [.breakfast, .lunch, .dinner].first { !logged.contains($0) } ?? .snack
    }

    /// "today", "yesterday" or a weekday, for the middle of a sentence. Older days give their date.
    func canopyDayPhrase(_ day: String) -> String {
        guard day != todayDayIdentifier, let date = date(fromCentralDayIdentifier: day) else { return "today" }
        if centralCalendar.isDateInYesterday(date) { return "yesterday" }
        let isRecent = date > (centralCalendar.date(byAdding: .day, value: -7, to: Date()) ?? date)
        return date.formatted(isRecent ? .dateTime.weekday(.wide) : .dateTime.month(.abbreviated).day())
    }

    var canopyLastExercise: ExerciseEntry? {
        (exercises + dailyExerciseArchive.values.joined()).max { $0.createdAt < $1.createdAt }
    }

    // MARK: - Any day's exercise

    func canopyDay(ofExercise id: UUID) -> String? {
        if isDayRolloverPending { applyCentralTimeTransitions(forceMenuReload: false) }
        if exercises.contains(where: { $0.id == id }) { return todayDayIdentifier }
        return dailyExerciseArchive.first { $0.value.contains { $0.id == id } }?.key
    }

    private func canopyExercises(on day: String) -> [ExerciseEntry] {
        day == todayDayIdentifier ? exercises : exercises(forDayIdentifier: day)
    }

    /// Today's list saves itself and works out its burn when it changes; a past day is saved and recounted here.
    private func changeCanopyExercises(on day: String, _ change: (inout [ExerciseEntry]) -> Void) {
        if isDayRolloverPending { applyCentralTimeTransitions(forceMenuReload: false) }
        let before = canopyExercises(on: day)
        var logged = before
        change(&logged)
        guard logged != before else { return }
        guard day != todayDayIdentifier else {
            withAnimation(.snappy) { exercises = logged }
            return
        }
        withAnimation(.snappy) {
            dailyExerciseArchive[day] = logged
            recountCanopyBurn(on: day, from: before, to: logged)
        }
        saveDailyExerciseArchive()
        recordSyncChanges(from: before, to: logged, isSame: ==)
        recountCalorieBalance(afterChanging: day)
    }

    /// Moves a finished day's burn, and the goal that follows it, by what its exercise changed.
    private func recountCanopyBurn(on day: String, from before: [ExerciseEntry], to after: [ExerciseEntry]) {
        // A weight plan's burn comes from weigh-ins, and a day without a saved burn has nothing to correct.
        guard caloriePlanningMode == .calorieBased, let saved = dailyBurnedCalorieArchive[day] else { return }
        let tracked = adjustmentLedger.days[day]
        let burned = CalorieModelEngine.burned(
            changing: saved, from: before, to: after,
            activity: tracked?.activity, resting: tracked?.resting ?? resolvedBMRCalories,
            profile: resolvedBMRProfile, adjustment: savedAdjustment(for: day)
        )
        guard burned != saved else { return }
        dailyBurnedCalorieArchive[day] = burned
        saveDailyBurnedCalorieArchive()
        if goalTypeForDay(day) != .fixed, let goal = dailyCalorieGoalArchive[day] {
            dailyCalorieGoalArchive[day] = max(goal + burned - saved, 1)
            saveDailyCalorieGoalArchive()
        }
        reconcileAdjustmentDay(day)
        refreshLearnedBurn()
    }

    func removeCanopyExercise(_ id: UUID) {
        guard let day = canopyDay(ofExercise: id) else { return }
        changeCanopyExercises(on: day) { $0.removeAll { $0.id == id } }
    }

    func updateCanopyExercise(_ old: ExerciseEntry, with draft: AddExerciseDraft) {
        guard let day = canopyDay(ofExercise: old.id) else { return }
        changeCanopyExercises(on: day) { logged in
            guard let index = logged.firstIndex(where: { $0.id == old.id }) else { return }
            var walking = 0
            if draft.exerciseType == .running {
                walking = ExerciseCalorieService.walkingEquivalentCalories(
                    type: .running, durationMinutes: draft.durationMinutes, distanceMiles: draft.distanceMiles,
                    weightPounds: resolvedBMRProfile?.weightPounds ?? 170
                )
                if day == todayDayIdentifier {
                    let others = CalorieModelEngine.reclassifiedWalkingCalories(
                        exercises: exercises.filter { $0.id != old.id } + effectiveTodayHealthWorkouts,
                        stepCalories: activityCaloriesToday, profile: resolvedBMRProfile
                    )
                    walking = min(walking, max(activityCaloriesToday - others, 0))
                }
            }
            logged[index] = ExerciseEntry(
                id: old.id,
                exerciseType: draft.exerciseType,
                customName: draft.customName,
                symbolName: draft.exerciseType == old.exerciseType ? old.symbolName : nil,
                durationMinutes: draft.durationMinutes,
                distanceMiles: draft.distanceMiles,
                calories: draft.calories,
                reclassifiedWalkingCalories: walking,
                createdAt: old.createdAt
            )
        }
        Haptics.notification(.success)
    }

    // MARK: - Deleting other things

    func deleteCanopyExercise(_ exercise: ExerciseEntry) {
        guard let day = canopyDay(ofExercise: exercise.id) else { return }
        let removed = canopyExercises(on: day).enumerated().filter { $0.element.id == exercise.id }
        changeCanopyExercises(on: day) { $0.removeAll { $0.id == exercise.id } }
        Haptics.removal()
        offerCanopyUndo("Deleted \(exercise.displayTitle)") {
            changeCanopyExercises(on: day) { $0.putBack(removed) }
        }
    }

    func deleteCanopySavedFood(_ food: QuickAddFood) {
        let removed = quickAddFoods.enumerated().filter { $0.element.id == food.id }
        guard !removed.isEmpty else { return }
        withAnimation(.snappy) { quickAddFoods.removeAll { $0.id == food.id } }
        Haptics.removal()
        offerCanopyUndo("Deleted \(food.name)") {
            withAnimation(.snappy) { quickAddFoods.putBack(removed) }
        }
    }

    func deleteCanopyRecipe(_ recipe: Recipe) {
        let removed = recipes.enumerated().filter { $0.element.id == recipe.id }
        guard !removed.isEmpty else { return }
        withAnimation(.snappy) { recipes.removeAll { $0.id == recipe.id } }
        Haptics.removal()
        offerCanopyUndo("Deleted \(recipe.name)") {
            withAnimation(.snappy) { recipes.putBack(removed) }
        }
    }

    // MARK: - Undo

    /// Says what was logged, with a way to take it back.
    func confirmCanopyLog(_ count: Int, on day: String? = nil, saying text: String? = nil, undo: @escaping () -> Void) {
        addConfirmationTask?.cancel()
        barcodeErrorToastTask?.cancel()
        barcodeErrorToastMessage = nil
        isAddConfirmationPresented = false
        // Along with whatever was open over the scanner, which would otherwise open again without it.
        if canopy.isScanning {
            canopy.isScanning = false
            canopy.sheet = nil
        }
        Haptics.notification(.success)
        let day = canopyDayPhrase(day ?? todayDayIdentifier)
        offerCanopyUndo(text ?? (count == 1 ? "Added to \(day)" : "Added \(count) foods to \(day)"), isAdded: true, restore: undo)
    }

    func offerCanopyUndo(_ text: String, isAdded: Bool = false, restore: @escaping () -> Void) {
        let undo = CanopyUndo(text: text, isAdded: isAdded, restore: restore)
        withAnimation(.snappy) { canopy.undo = undo }
        AccessibilityNotification.Announcement("\(text). Undo is available.").post()
        Task {
            // VoiceOver needs longer to read it out and reach the button.
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 8 : 3))
            guard canopy.undo?.id == undo.id else { return }
            withAnimation(.snappy) { canopy.undo = nil }
        }
    }

    func performCanopyUndo(_ undo: CanopyUndo) {
        withAnimation(.snappy) { canopy.undo = nil }
        undo.restore()
        Haptics.impact(.light)
    }
}

extension MealEntry {
    /// Says what changed: the new amount, or the food when more than that is different. Nil when the calories and
    /// nutrients are the same, as after picking another meal, since that is easy to change back.
    func canopyChange(from old: MealEntry) -> String? {
        let isSame = name == old.name && mealGroup == old.mealGroup
        let nutrients = nutrientValues.filter { $0.value > 0 }, oldNutrients = old.nutrientValues.filter { $0.value > 0 }
        let (amount, unit) = canopyServing, (oldAmount, oldUnit) = old.canopyServing
        if calories == old.calories, nutrients == oldNutrients { return nil }
        if isSame, let amount, let unit, let oldAmount, unit == oldUnit, amount != oldAmount,
           abs(Double(calories) - Double(old.calories) * amount / oldAmount) <= amount / oldAmount + 1 {
            return "Changed to \(CanopyUnit(unit).text(amount))"
        }
        return "Changed \(name)"
    }

    private var canopyServing: (amount: Double?, unit: String?) {
        (loggedRecipe?.servingAmount ?? servingAmount, loggedRecipe?.servingUnit ?? servingUnit)
    }
}

extension Array where Element: Identifiable {
    /// Returns removed items to where they were, skipping any that are already back.
    mutating func putBack(_ removed: [(offset: Int, element: Element)]) {
        for item in removed where !contains(where: { $0.id == item.element.id }) {
            insert(item.element, at: Swift.min(item.offset, count))
        }
    }
}
