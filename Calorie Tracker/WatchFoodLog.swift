import Foundation

// Shared by the iPhone and Watch apps: what they send each other to log food from the Watch.
// Everything travels as JSON text, because the sync payloads are also compared as JSON.

/// A food the Watch offers. The iPhone keeps the rest of it, such as its nutrients.
nonisolated struct WatchFood: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let calories: Int
}

/// The foods usually eaten at each meal.
nonisolated struct WatchFoodMenu: Codable, Equatable {
    static let payloadKey = "watchFoodMenu"

    /// By meal, most likely first.
    var foods: [String: [WatchFood]] = [:]
    /// The meal for each half hour of the day, as the iPhone would choose it.
    var schedule: [String] = []

    func meal(at date: Date, calendar: Calendar = .current) -> String {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let slot = (time.hour ?? 0) * 2 + (time.minute ?? 0) / 30
        return schedule.indices.contains(slot) ? schedule[slot] : "snack"
    }
}

/// Something logged or taken back on the Watch.
nonisolated struct WatchLogRequest: Codable, Equatable {
    static let payloadKey = "watchLogRequest"
    /// Requests the iPhone has received, so the Watch can stop adding them itself.
    static let receivedKey = "watchLogReceived"

    enum Action: String, Codable { case add, remove }

    var action: Action
    /// The log entry's.
    let id: UUID
    let foodID: String
    let name: String
    let calories: Int
    let meal: String
    let date: Date
    let timeZoneOffset: Int

    var payload: [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return [Self.payloadKey: String(decoding: data, as: UTF8.self)]
    }

    init(food: WatchFood, meal: String, id: UUID = UUID(), date: Date = Date(), timeZone: TimeZone = .current) {
        action = .add
        self.id = id
        foodID = food.id
        name = food.name
        calories = food.calories
        self.meal = meal
        self.date = date
        timeZoneOffset = timeZone.secondsFromGMT(for: date)
    }

    init?(payload: [String: Any]) {
        guard let text = payload[Self.payloadKey] as? String,
              let request = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)) else { return nil }
        self = request
    }

    var removal: WatchLogRequest {
        var copy = self
        copy.action = .remove
        return copy
    }
}

/// The Watch's side: what was logged here that the iPhone hasn't counted yet.
nonisolated struct WatchLogOutbox: Codable, Equatable {
    /// Logged here and not yet in what the iPhone sends.
    private(set) var unconfirmed: [WatchLogRequest] = []
    /// Not handed over for sending yet.
    private(set) var unsent: [WatchLogRequest] = []
    /// Taken back here. The iPhone may still send them for a moment.
    private(set) var removed: [UUID] = []

    mutating func add(_ request: WatchLogRequest) {
        unconfirmed.append(request)
        unsent.append(request)
    }

    mutating func remove(_ request: WatchLogRequest) {
        unconfirmed.removeAll { $0.id == request.id }
        removed = (removed + [request.id]).suffix(50)
        if unsent.contains(where: { $0.id == request.id }) {
            unsent.removeAll { $0.id == request.id }
        } else {
            unsent.append(request.removal)
        }
    }

    mutating func takeUnsent() -> [WatchLogRequest] {
        defer { unsent = [] }
        return unsent
    }

    mutating func confirm(_ ids: Set<UUID>) {
        unconfirmed.removeAll { ids.contains($0.id) }
    }
}

/// The iPhone's side: what the Watch logged that the app hasn't put in the log yet. The same request can come twice,
/// and taking something back can overtake it.
nonisolated struct WatchLogInbox: Codable, Equatable {
    private(set) var waiting: [WatchLogRequest] = []
    /// Added already, or taken back before that.
    private(set) var settled: [UUID] = []

    mutating func receive(_ request: WatchLogRequest) {
        switch request.action {
        case .add:
            guard !settled.contains(request.id), !waiting.contains(where: { $0.id == request.id }) else { return }
            waiting.append(request)
        case .remove:
            let isAdded = !waiting.contains { $0.id == request.id && $0.action == .add }
            waiting.removeAll { $0.id == request.id }
            settle([request.id])
            if isAdded { waiting.append(request) }
        }
    }

    /// Everything waiting, which is then considered done.
    mutating func take() -> [WatchLogRequest] {
        defer { waiting = [] }
        settle(waiting.map(\.id))
        return waiting
    }

    private mutating func settle(_ ids: [UUID]) {
        settled = (settled.filter { !ids.contains($0) } + ids).suffix(200)
    }

    /// - Parameter includingWaiting: True when the totals sent along already count what is waiting.
    func received(includingWaiting: Bool) -> [String] {
        (settled.suffix(30) + (includingWaiting ? waiting.map(\.id) : [])).map(\.uuidString)
    }
}
