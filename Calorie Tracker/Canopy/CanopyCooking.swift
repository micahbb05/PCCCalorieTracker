import SwiftUI
import UserNotifications

/// What has been done in the recipes being cooked, so it's all still there after leaving the steps.
@MainActor
@Observable
final class CanopyCooking {
    struct CookTimer: Codable, Equatable, Identifiable {
        var id = UUID()
        let step: Int
        let seconds: Int
        let end: Date
    }

    struct Progress: Codable, Equatable {
        /// A recipe whose steps have changed starts over.
        var steps: [String]
        var done: Set<Int> = []
        /// Servings, or batches when the recipe isn't measured in servings. Nil for as much as the recipe makes.
        var amount: Double?
        var timers: [CookTimer] = []
        var updated: Date
    }

    static let shared = CanopyCooking()
    /// After this long, the recipe is being made again rather than still.
    private static let lifetime: TimeInterval = 12 * 3600
    private static let key = "canopyCookingData"

    private var progress: [UUID: Progress] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let rings: Bool

    /// - Parameter rings: False in tests, which shouldn't ask to send notifications.
    init(defaults: UserDefaults = .standard, rings: Bool = true) {
        self.defaults = defaults
        self.rings = rings
        progress = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([UUID: Progress].self, from: $0) } ?? [:]
    }

    func progress(on recipe: UUID, steps: [String], now: Date = Date()) -> Progress {
        guard let saved = progress[recipe], saved.steps == steps, !Self.isOld(saved, now) else { return Progress(steps: steps, updated: now) }
        return saved
    }

    private static func isOld(_ progress: Progress, _ now: Date) -> Bool {
        now > max(progress.updated, progress.timers.map(\.end).max() ?? .distantPast).addingTimeInterval(lifetime)
    }

    private func change(_ recipe: UUID, _ steps: [String], _ now: Date, _ edit: (inout Progress) -> Void) {
        let before = progress[recipe]?.timers ?? []
        var new = self.progress(on: recipe, steps: steps, now: now)
        edit(&new)
        new.updated = now
        cancel(before.filter { !new.timers.contains($0) })
        progress = progress.filter { !Self.isOld($0.value, now) }
        progress[recipe] = new
        defaults.set(try? JSONEncoder().encode(progress), forKey: Self.key)
    }

    /// Ticking a step off also ends its timers.
    func toggle(_ step: Int, of recipe: UUID, steps: [String], now: Date = Date()) {
        change(recipe, steps, now) {
            $0.done.formSymmetricDifference([step])
            if $0.done.contains(step) { $0.timers.removeAll { $0.step == step } }
        }
    }

    func setAmount(_ amount: Double, of recipe: UUID, steps: [String], now: Date = Date()) {
        change(recipe, steps, now) { $0.amount = amount }
    }

    func start(_ seconds: Int, step: Int, of recipe: UUID, named name: String, steps: [String], now: Date = Date()) {
        let timer = CookTimer(step: step, seconds: seconds, end: now.addingTimeInterval(Double(seconds)))
        change(recipe, steps, now) {
            $0.timers.removeAll { $0.step == step && $0.seconds == seconds }
            $0.timers.append(timer)
        }
        if rings { Task { await ring(timer, name) } }
    }

    func stop(_ timer: CookTimer, of recipe: UUID, steps: [String], now: Date = Date()) {
        change(recipe, steps, now) { $0.timers.removeAll { $0.id == timer.id } }
    }

    // MARK: - Ringing

    private static let prefix = "cook-timer."

    nonisolated static func isTimer(notification id: String) -> Bool { id.hasPrefix("cook-timer.") }

    private func ring(_ timer: CookTimer, _ name: String) async {
        let center = UNUserNotificationCenter.current()
        // Only asks the first time: asking again once it's allowed doesn't always get an answer.
        let allowed: Bool = switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) == true
        case .denied: false
        default: true
        }
        guard allowed,
              progress.values.contains(where: { $0.timers.contains(timer) }), timer.end.timeIntervalSinceNow > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(Self.length(timer.seconds)) timer is done"
        content.body = "Step \(timer.step + 1)\(name.isEmpty ? "" : " of \(name)")"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: timer.end.timeIntervalSinceNow, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: Self.prefix + timer.id.uuidString, content: content, trigger: trigger))
        // It may have been stopped while this was being set.
        if !progress.values.contains(where: { $0.timers.contains(timer) }) { cancel([timer]) }
    }

    private func cancel(_ timers: [CookTimer]) {
        guard rings, !timers.isEmpty else { return }
        let ids = timers.map { Self.prefix + $0.id.uuidString }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// "15 min", "1 hr 30 min" or "30 sec".
    nonisolated static func length(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, rest = seconds % 60
        return [(hours, "hr"), (minutes, "min"), (rest, "sec")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " ")
    }
}
