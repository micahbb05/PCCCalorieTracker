import Foundation

/// Where the iPhone keeps what the Watch offers and what was logged on it.
struct WatchFoodStore {
    static let didReceive = Notification.Name("CalorieTrackerWatchLogReceived")
    static let watchAppIsReady = Notification.Name("CalorieTrackerWatchAppIsReady")

    /// A food offered on the Watch, as it would be logged.
    struct Offer: Codable {
        let entry: MealEntry
        let savedFoodID: UUID?
        let offeredAt: Date
    }

    private enum Key {
        static let inbox = "watchLogInboxData"
        static let menu = "watchFoodMenuData"
        static let offers = "watchFoodOffersData"
    }

    var defaults = UserDefaults.standard

    private func load<T: Decodable>(_ key: String) -> T? {
        defaults.string(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        guard let text = StableJSON.string(value), text != defaults.string(forKey: key) else { return }
        defaults.set(text, forKey: key)
    }

    // MARK: - Foods offered

    var menuText: String? { defaults.string(forKey: Key.menu) }

    /// Foods offered lately are kept a while, since the Watch may not have the new list yet.
    func offer(_ foods: [MealGroup: [(entry: MealEntry, savedFoodID: UUID?)]], schedule: [MealGroup], now: Date = Date()) {
        var offers: [String: Offer] = load(Key.offers) ?? [:]
        offers = offers.filter { now.timeIntervalSince($0.value.offeredAt) < 14 * 86_400 }
        var menu = WatchFoodMenu(schedule: schedule.map(\.rawValue))
        for (meal, items) in foods {
            menu.foods[meal.rawValue] = items.map { item in
                let amount = item.entry.servingAmount ?? item.entry.loggedRecipe?.servingAmount ?? 1
                let id = "\(item.savedFoodID?.uuidString ?? item.entry.name)|\(amount)|\(item.entry.calories)"
                offers[id] = Offer(entry: item.entry, savedFoodID: item.savedFoodID, offeredAt: now)
                return WatchFood(id: id, name: item.entry.name, calories: item.entry.calories)
            }
        }
        save(offers, Key.offers)
        save(menu, Key.menu)
    }

    /// What every update to the Watch carries.
    func payload(includingWaiting: Bool) -> [String: Any] {
        var payload: [String: Any] = [WatchLogRequest.receivedKey: inbox.received(includingWaiting: includingWaiting)]
        payload[WatchFoodMenu.payloadKey] = menuText
        return payload
    }

    // MARK: - Food logged

    var inbox: WatchLogInbox { load(Key.inbox) ?? WatchLogInbox() }

    /// - Returns: False when it had already come another way.
    @discardableResult
    func receive(_ request: WatchLogRequest) -> Bool {
        let before = inbox
        var inbox = before
        inbox.receive(request)
        save(inbox, Key.inbox)
        return inbox != before
    }

    /// What the Watch logged and took back since the last time, for the app to put in the log.
    func take() -> (added: [(entry: MealEntry, savedFoodID: UUID?)], removed: [UUID]) {
        var inbox = inbox
        guard !inbox.waiting.isEmpty else { return ([], []) }
        let requests = inbox.take()
        let result = resolved(requests)
        save(inbox, Key.inbox)
        return result
    }

    private func resolved(_ requests: [WatchLogRequest]) -> (added: [(entry: MealEntry, savedFoodID: UUID?)], removed: [UUID]) {
        let offers: [String: Offer] = load(Key.offers) ?? [:]
        let added = requests.filter { $0.action == .add }.map { request in
            let offer = offers[request.foodID]
            let entry = MealEntry(
                id: request.id,
                name: request.name,
                calories: request.calories,
                nutrientValues: offer?.entry.nutrientValues ?? [:],
                loggedCount: offer?.entry.loggedCount,
                servingAmount: offer?.entry.servingAmount,
                servingUnit: offer?.entry.servingUnit,
                loggedRecipe: offer?.entry.loggedRecipe,
                createdAt: request.date,
                mealGroup: MealGroup(rawValue: request.meal) ?? .snack,
                timeZoneOffset: request.timeZoneOffset,
                exactNutrition: offer?.entry.exactNutrition
            )
            return (entry: entry, savedFoodID: offer?.savedFoodID)
        }
        return (added, requests.filter { $0.action == .remove }.map(\.id))
    }

    /// A day's food with what is still waiting, for the widget, the Watch and Siri while the app is closed.
    func withWaiting(_ entries: [MealEntry], on day: String) -> [MealEntry] {
        let waiting = inbox.waiting
        guard !waiting.isEmpty else { return entries }
        let (added, removed) = resolved(waiting)
        let known = Set(entries.map(\.id))
        return entries.filter { !removed.contains($0.id) } + added.map(\.entry).filter {
            !known.contains($0.id) && CalorieModelEngine.dayIdentifier(for: $0.createdAt) == day
        }
    }
}
