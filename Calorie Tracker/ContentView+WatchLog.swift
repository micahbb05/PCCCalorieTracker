import SwiftUI

/// Food logged on the Watch.
extension ContentView {

    /// Puts what the Watch logged in the log. Only while the app is open: in the background SwiftUI may not save it.
    func takeInWatchLogs() {
        let store = WatchFoodStore()
        guard hasCompletedOnboarding, !store.inbox.waiting.isEmpty else { return }
        if isDayRolloverPending { applyCentralTimeTransitions(forceMenuReload: false) }
        let (added, removed) = store.take()
        let new = added.filter { canopyDay(of: $0.entry.id) == nil }
        for (day, items) in Dictionary(grouping: new, by: { centralDayIdentifier(for: $0.entry.createdAt) }) {
            addCanopyEntries(items.map(\.entry), on: day)
        }
        markQuickAddFoodsRecentlyUsed(ids: Set(new.compactMap(\.savedFoodID)))
        for id in removed { removeCanopyEntries([id]) }
        pushWatchSnapshot()
    }

    /// Works out what the Watch should offer. It goes through the whole log, so this runs as the app is closed.
    func updateWatchFoods() {
        guard hasCompletedOnboarding else { return }
        let library = canopySources.library()
        let now = Date()
        var foods: [MealGroup: [(entry: MealEntry, savedFoodID: UUID?)]] = [:]
        for meal in MealGroup.allCases {
            let usual = library.suggestions[meal] ?? []
            foods[meal] = (usual.isEmpty ? library.recent : usual).prefix(6).map { food in
                var savedID: UUID?
                if case let .saved(id) = food.origin { savedID = id }
                return (canopyEntry(CanopyPortion(food), meal: meal, date: now, timeZoneOffset: nil), savedID)
            }
        }
        let midnight = centralCalendar.startOfDay(for: now)
        let schedule = (0..<48).map { slot in
            // For the whole day ahead, so what was just logged doesn't count.
            MealGroup.suggested(
                for: centralCalendar.date(bySettingHour: slot / 2, minute: slot % 2 * 30 + 15, second: 0, of: midnight) ?? now,
                archive: dailyEntryArchive, calendar: centralCalendar
            )
        }
        WatchFoodStore().offer(foods, schedule: schedule, now: now)
        pushWatchSnapshot()
    }
}
