import SwiftUI

/// Something just deleted that can still be put back.
struct CanopyUndo: Identifiable {
    let id = UUID()
    let text: String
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
        changeCanopyFood(on: day) { logged in
            if let index = logged.firstIndex(where: { $0.id == updated.id }) { logged[index] = updated }
        }
        editingEntry = nil
        Haptics.notification(.success)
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

    // MARK: - Deleting other things

    func deleteCanopyExercise(_ exercise: ExerciseEntry) {
        let day = todayDayIdentifier
        let removed = exercises.enumerated().filter { $0.element.id == exercise.id }
        deleteExercise(exercise)
        offerCanopyUndo("Deleted \(exercise.displayTitle)") {
            guard day == todayDayIdentifier, !isDayRolloverPending else { return }
            withAnimation(.snappy) { exercises.putBack(removed) }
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

    private func offerCanopyUndo(_ text: String, restore: @escaping () -> Void) {
        let undo = CanopyUndo(text: text, restore: restore)
        withAnimation(.snappy) { canopy.undo = undo }
        AccessibilityNotification.Announcement("\(text). Undo is available.").post()
        Task {
            try? await Task.sleep(for: .seconds(6))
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

extension Array where Element: Identifiable {
    /// Returns removed items to where they were, skipping any that are already back.
    mutating func putBack(_ removed: [(offset: Int, element: Element)]) {
        for item in removed where !contains(where: { $0.id == item.element.id }) {
            insert(item.element, at: Swift.min(item.offset, count))
        }
    }
}
