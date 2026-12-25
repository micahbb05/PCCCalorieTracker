import ActivityKit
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
        var end: Date
        /// Kept when time is added. Nil in timers from before that was possible.
        var start: Date?

        /// Counts down by itself.
        var countdown: Text { Text(timerInterval: (start ?? end.addingTimeInterval(-Double(seconds)))...end, countsDown: true) }
    }

    /// A timer to show outside its recipe.
    struct Running: Equatable, Identifiable {
        let timer: CookTimer
        /// As it's being cooked, with its steps and page.
        let recipe: Recipe
        var id: UUID { timer.id }
        var steps: [String] { recipe.steps ?? [] }
        var stepText: String { steps.indices.contains(timer.step) ? steps[timer.step] : "" }
    }

    struct Progress: Codable, Equatable {
        /// A recipe whose steps have changed starts over.
        var steps: [String]
        var done: Set<Int> = []
        /// Servings, or batches when the recipe isn't measured in servings. Nil for as much as the recipe makes.
        var amount: Double?
        var timers: [CookTimer] = []
        var updated: Date
        /// What is being cooked, to come back to from a timer.
        var recipe: Recipe?
    }

    static let shared = CanopyCooking()
    /// After this long, the recipe is being made again rather than still.
    private static let lifetime: TimeInterval = 12 * 3600
    /// A timer that ended this long ago has been dealt with, so it's only shown in its recipe.
    private static let doneLifetime: TimeInterval = 30 * 60
    private static let key = "canopyCookingData"

    /// Timers from every recipe, ending first to last. Changes only when a timer does, because the whole app shows it.
    private(set) var running: [Running] = []
    private var progress: [UUID: Progress] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let rings: Bool

    /// - Parameter rings: False in tests, which shouldn't ask to send notifications.
    init(defaults: UserDefaults = .standard, rings: Bool = true) {
        self.defaults = defaults
        self.rings = rings
        progress = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([UUID: Progress].self, from: $0) } ?? [:]
        updateRunning(Date())
    }

    /// Lets the Lock Screen's buttons reach the timers.
    func connectActivity() {
        CookTimerActions.addMinute = { [self] in addMinute(to: $0); await work?.value }
        CookTimerActions.stop = { [self] in stop($0); await work?.value }
    }

    /// Drops timers that ended a while ago.
    func refresh() {
        updateRunning(Date())
        // Also brings a card left from before up to date.
        showActivity()
    }

    private func updateRunning(_ now: Date) {
        let new = progress.values
            .flatMap { progress in progress.recipe.map { recipe in progress.timers.map { Running(timer: $0, recipe: recipe) } } ?? [] }
            .filter { now < $0.timer.end.addingTimeInterval(Self.doneLifetime) }
            .sorted { $0.timer.end < $1.timer.end }
        if new != running { running = new }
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
        let shown = running
        updateRunning(now)
        if running != shown { showActivity() }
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

    func start(_ seconds: Int, step: Int, of recipe: Recipe, steps: [String], page: URL? = nil, now: Date = Date()) {
        let timer = CookTimer(step: step, seconds: seconds, end: now.addingTimeInterval(Double(seconds)), start: now)
        var cooked = recipe
        cooked.steps = steps
        cooked.link = page?.absoluteString
        change(recipe.id, steps, now) {
            $0.recipe = cooked
            $0.timers.removeAll { $0.step == step && $0.seconds == seconds }
            $0.timers.append(timer)
        }
        ring(timer, recipe.name)
    }

    /// One more minute, from now when it's already done.
    func addMinute(to id: UUID, now: Date = Date()) {
        guard let (recipe, saved, index) = find(id) else { return }
        var timer = saved.timers[index]
        timer.end = max(timer.end, now).addingTimeInterval(60)
        change(recipe, saved.steps, now) { $0.timers[index] = timer }
        ring(timer, saved.recipe?.name ?? "")
    }

    func stop(_ id: UUID, now: Date = Date()) {
        guard let (recipe, saved, _) = find(id) else { return }
        change(recipe, saved.steps, now) { $0.timers.removeAll { $0.id == id } }
    }

    private func find(_ timer: UUID) -> (UUID, Progress, Int)? {
        for (recipe, saved) in progress {
            if let index = saved.timers.firstIndex(where: { $0.id == timer }) { return (recipe, saved, index) }
        }
        return nil
    }

    /// The timer to show where there's room for one: the next to end, or the last that did.
    static func next(in running: [Running], at now: Date = Date()) -> Running? {
        running.first { $0.timer.end > now } ?? running.last
    }

    // MARK: - Lock Screen

    /// The last of the alerts and cards being set, one after another.
    @ObservationIgnored private var work: Task<Void, Never>?

    private func afterOthers(_ next: @escaping () async -> Void) {
        guard rings else { return }
        work = Task { [work] in
            await work?.value
            await next()
        }
    }

    private func showActivity() {
        afterOthers { [self] in
            let activities = Activity<CookTimerAttributes>.activities
            guard let content = activityContent() else {
                for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
                return
            }
            if let activity = activities.first(where: { $0.activityState == .active || $0.activityState == .stale }) {
                await activity.update(content)
            // A card swiped away comes back only with a new timer.
            } else if content.state.rows.contains(where: { $0.start.timeIntervalSinceNow > -10 }) {
                _ = try? Activity.request(attributes: CookTimerAttributes(), content: content)
            }
        }
    }

    private func activityContent() -> ActivityContent<CookTimerAttributes.ContentState>? {
        guard let first = running.first else { return nil }
        let isOneRecipe = running.allSatisfy { $0.recipe.id == first.recipe.id }
        // Ones still going come before ones already done.
        let now = Date()
        let shown = (running.filter { $0.timer.end > now } + running.filter { $0.timer.end <= now }.reversed()).prefix(2)
        let rows = shown.sorted { $0.timer.end < $1.timer.end }.map { item in
            CookTimerAttributes.ContentState.Row(
                id: item.id, step: String(item.stepText.prefix(80)), start: item.timer.start ?? Date(), end: item.timer.end
            )
        }
        let title = isOneRecipe && !first.recipe.name.isEmpty ? String(first.recipe.name.prefix(80)) : "Cooking"
        // Going stale draws the card again, which is how it says Done with the app closed.
        let nextEnd = running.map(\.timer.end).first { $0 > Date() }
        return ActivityContent(
            state: .init(title: title, rows: rows, others: running.count - rows.count, nextEnd: nextEnd), staleDate: nextEnd
        )
    }

    // MARK: - Ringing

    private static let prefix = "cook-timer."

    nonisolated static func isTimer(notification id: String) -> Bool { id.hasPrefix("cook-timer.") }

    private func ring(_ timer: CookTimer, _ name: String) {
        afterOthers { [self] in await schedule(timer, name) }
    }

    private func schedule(_ timer: CookTimer, _ name: String) async {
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
