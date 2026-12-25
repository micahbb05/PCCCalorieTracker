// Calorie Tracker 2026

import Foundation
import UserNotifications

extension Notification.Name {
    static let cloudKitAppStateDidChange = Notification.Name("cloudKitAppStateDidChange")
}

typealias StoredVenueMenuCache = [DiningVenue: [NutrisliceMenuService.MenuType: NutrisliceMenu]]
typealias StoredVenueMenuSignatureCache = [DiningVenue: [NutrisliceMenuService.MenuType: String]]

final class SmartMealReminderService {
    static let shared = SmartMealReminderService()
    private static let remindableMealGroups: [MealGroup] = MealGroup.logDisplayOrder.filter { $0 != .snack }

    struct ReminderTarget: Equatable {
        let mealGroup: MealGroup
        let dayIdentifier: String
        let fireDate: Date
    }

    private let notificationCenter = UNUserNotificationCenter.current()
    private static let notificationPrefix = "smart-meal-reminder."
    private let deliveredReminderDaysDefaultsKey = "smartMealReminderDeliveredDaysByMealGroup"
    private let scheduledDatesDefaultsKey = "smartMealReminderScheduledDates"
    private static let lookbackDays = 56
    /// Tracking has to be recent, so old habits don't bring reminders back.
    private static let recentDays = 14
    private static let minimumLoggedDays = 4
    /// How often a meal has to be eaten on days like this one.
    private static let minimumLikelihood = 0.35
    /// A day this many days ago counts half as much as today.
    private static let habitHalfLifeDays = 21.0
    /// How much a weekday says about a weekend, and the other way around.
    private static let otherKindOfDayWeight = 0.2
    private static let maximumSameWeekdayWeight = 10
    /// How long after the usual time to wait. Steady meals get the shortest wait and irregular ones a longer one.
    private static let waitMinutes = 30...90
    private static let latestMinutes = 23 * 60 + 45
    /// Later than this, a missed reminder isn't worth sending anymore.
    private static let catchUpWindowMinutes = 120
    private static let catchUpDelaySeconds: TimeInterval = 90
    /// Reminders only change while the app runs, so the days after today are set ahead. They stop after this
    /// many days without opening it.
    static let daysAhead = 6
    private let minimumLeadTimeSeconds: TimeInterval = 60

    private init() {}

    func requestAuthorizationIfNeeded(completion: @escaping (Bool) -> Void) {
        notificationCenter.getNotificationSettings { [weak self] settings in
            guard self != nil else {
                completion(false)
                return
            }

            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                completion(true)
            case .notDetermined:
                self?.notificationCenter.requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
                    completion(granted)
                }
            case .denied:
                completion(false)
            @unknown default:
                completion(false)
            }
        }
    }

    func refreshReminders(
        enabled: Bool,
        now: Date,
        calendar: Calendar,
        dailyEntryArchive: [String: [MealEntry]],
        todayDayIdentifier: String
    ) {
        guard enabled else {
            cancelReminders(includeDelivered: true)
            return
        }

        notificationCenter.getNotificationSettings { [weak self] settings in
            guard let self else { return }

            let isAuthorized: Bool
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                isAuthorized = true
            default:
                isAuthorized = false
            }

            guard isAuthorized else {
                self.cancelReminders(includeDelivered: true)
                return
            }

            self.notificationCenter.getDeliveredNotifications { notifications in
                self.notificationCenter.getPendingNotificationRequests { pending in
                    let delivered = self.deliveredReminderGroups(
                        from: notifications,
                        now: now,
                        calendar: calendar,
                        todayDayIdentifier: todayDayIdentifier
                    )
                    let targets = Self.reminderTargets(
                        now: now,
                        calendar: calendar,
                        dailyEntryArchive: dailyEntryArchive,
                        todayDayIdentifier: todayDayIdentifier,
                        deliveredToday: delivered
                    )

                    self.notificationCenter.removePendingNotificationRequests(
                        withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.notificationPrefix) }
                    )
                    for target in targets { self.scheduleNotification(for: target) }
                    UserDefaults.standard.set(
                        Dictionary(uniqueKeysWithValues: targets.map { (self.notificationID(for: $0), $0.fireDate) }),
                        forKey: self.scheduledDatesDefaultsKey
                    )
                }
            }
        }
    }

    private func cancelReminders(includeDelivered: Bool) {
        UserDefaults.standard.removeObject(forKey: scheduledDatesDefaultsKey)
        notificationCenter.getPendingNotificationRequests { pending in
            self.notificationCenter.removePendingNotificationRequests(
                withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.notificationPrefix) }
            )
        }
        guard includeDelivered else { return }
        notificationCenter.getDeliveredNotifications { delivered in
            self.notificationCenter.removeDeliveredNotifications(
                withIdentifiers: delivered.map(\.request.identifier).filter { $0.hasPrefix(Self.notificationPrefix) }
            )
        }
    }

    private func scheduleNotification(for target: ReminderTarget) {
        let content = UNMutableNotificationContent()
        content.title = "Time to log \(target.mealGroup.title.lowercased())?"
        content.body = "Add your meal when you're ready."
        content.sound = .default

        let fireTimeInterval = max(target.fireDate.timeIntervalSinceNow, minimumLeadTimeSeconds)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fireTimeInterval, repeats: false)
        let request = UNNotificationRequest(
            identifier: notificationID(for: target),
            content: content,
            trigger: trigger
        )
        notificationCenter.add(request)
    }

    /// Today's remaining reminders and those for the next few days.
    static func reminderTargets(
        now: Date,
        calendar: Calendar,
        dailyEntryArchive: [String: [MealEntry]],
        todayDayIdentifier: String,
        deliveredToday: Set<MealGroup>
    ) -> [ReminderTarget] {
        let loggedToday = Set((dailyEntryArchive[todayDayIdentifier] ?? []).map(\.mealGroup))
        let history = pastDays(now: now, calendar: calendar, dailyEntryArchive: dailyEntryArchive)
        let startOfToday = calendar.startOfDay(for: now)

        var targets: [ReminderTarget] = []
        for (index, group) in remindableMealGroups.enumerated() {
            guard history.filter({ $0.age <= recentDays && $0.meals.contains(group) }).count >= minimumLoggedDays
            else { continue }
            // Once a later meal is logged, this one was most likely skipped.
            let isPast = !loggedToday.isDisjoint(with: remindableMealGroups[index...])

            for offset in 0...daysAhead {
                guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday),
                      let minutes = reminderMinutes(for: group, on: day, calendar: calendar, history: history),
                      let usual = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
                else { continue }

                var fireDate = usual
                if offset == 0 {
                    guard !isPast, !deliveredToday.contains(group) else { continue }
                    if usual <= now {
                        guard now.timeIntervalSince(usual) <= Double(catchUpWindowMinutes * 60),
                              let latest = calendar.date(bySettingHour: 23, minute: 45, second: 0, of: day), now < latest
                        else { continue }
                        fireDate = now.addingTimeInterval(catchUpDelaySeconds)
                    }
                }
                targets.append(ReminderTarget(
                    mealGroup: group, dayIdentifier: dayID(for: day, calendar: calendar), fireDate: fireDate
                ))
            }
        }
        return targets.sorted { $0.fireDate < $1.fireDate }
    }

    /// What was logged on one past day.
    private struct PastDay {
        let age: Int
        let weekday: Int
        let meals: Set<MealGroup>
        /// When each meal was first logged. A meal added on another day has no time.
        let firstMinutes: [MealGroup: Int]
    }

    /// Every day since tracking began, up to the lookback. Days with nothing logged count too.
    private static func pastDays(
        now: Date,
        calendar: Calendar,
        dailyEntryArchive: [String: [MealEntry]]
    ) -> [PastDay] {
        var days: [PastDay] = []
        for age in 1...lookbackDays {
            guard let day = calendar.date(byAdding: .day, value: -age, to: now) else { continue }
            let identifier = dayID(for: day, calendar: calendar)
            let entries = dailyEntryArchive[identifier] ?? []

            var firstMinutes: [MealGroup: Int] = [:]
            for entry in entries {
                var local = calendar
                if let offset = entry.timeZoneOffset, let zone = TimeZone(secondsFromGMT: offset) { local.timeZone = zone }
                guard dayID(for: entry.createdAt, calendar: local) == identifier else { continue }
                let minutes = minutesIntoDay(entry.createdAt, calendar: local)
                firstMinutes[entry.mealGroup] = min(minutes, firstMinutes[entry.mealGroup] ?? minutes)
            }
            days.append(PastDay(
                age: age, weekday: calendar.component(.weekday, from: day),
                meals: Set(entries.map(\.mealGroup)), firstMinutes: firstMinutes
            ))
        }
        guard let first = days.lastIndex(where: { !$0.meals.isEmpty }) else { return [] }
        return Array(days[...first])
    }

    /// When to remind about a meal on a day, or nil when it isn't usually eaten on days like that.
    ///
    /// Weekends learn from weekends and weekdays from weekdays. The same day of the week counts for more the more
    /// weeks there are to learn from, and recent weeks count for more than old ones.
    private static func reminderMinutes(
        for group: MealGroup,
        on day: Date,
        calendar: Calendar,
        history: [PastDay]
    ) -> Int? {
        let weekday = calendar.component(.weekday, from: day)
        let sameWeekdayCount = history.filter { $0.weekday == weekday }.count
        let sameWeekdayWeight = Double(min(max(sameWeekdayCount * 2, 1), maximumSameWeekdayWeight))

        var total = 0.0
        var eaten = 0.0
        var times: [(minutes: Int, weight: Double)] = []
        for past in history {
            var weight = pow(0.5, Double(past.age) / habitHalfLifeDays)
            if past.weekday == weekday {
                weight *= sameWeekdayWeight
            } else if isWeekend(past.weekday) != isWeekend(weekday) {
                weight *= otherKindOfDayWeight
            }
            total += weight
            guard past.meals.contains(group) else { continue }
            eaten += weight
            if let minutes = past.firstMinutes[group] { times.append((minutes, weight)) }
        }
        guard total > 0, eaten / total >= minimumLikelihood, !times.isEmpty else { return nil }

        let usual = time(before: 0.5, of: times)
        // By this time it's logged on most days, so by then it was probably forgotten.
        let wait = time(before: 0.8, of: times) + 15 - usual
        return min(usual + min(max(wait, waitMinutes.lowerBound), waitMinutes.upperBound), latestMinutes)
    }

    /// The time by which a share of the meals, by weight, had been logged.
    private static func time(before share: Double, of times: [(minutes: Int, weight: Double)]) -> Int {
        let sorted = times.sorted { $0.minutes < $1.minutes }
        let goal = sorted.reduce(0) { $0 + $1.weight } * share
        var sum = 0.0
        for time in sorted {
            sum += time.weight
            if sum >= goal { return time.minutes }
        }
        return sorted.last?.minutes ?? 0
    }

    private static func isWeekend(_ weekday: Int) -> Bool {
        weekday == 1 || weekday == 7
    }

    /// Takes back a meal's reminder when it's logged with the app closed, by Siri or on the Watch.
    func mealWasLogged(_ mealGroup: MealGroup, on dayIdentifier: String) {
        notificationCenter.removePendingNotificationRequests(
            withIdentifiers: [Self.notificationID(for: mealGroup, on: dayIdentifier)]
        )
    }

    private func notificationID(for target: ReminderTarget) -> String {
        Self.notificationID(for: target.mealGroup, on: target.dayIdentifier)
    }

    private static func notificationID(for mealGroup: MealGroup, on dayIdentifier: String) -> String {
        "\(notificationPrefix)\(mealGroup.rawValue).\(dayIdentifier)"
    }

    /// Meals already reminded about today. iOS forgets a notification once it is tapped or cleared, so one whose
    /// time has passed counts too.
    private func deliveredReminderGroups(
        from notifications: [UNNotification],
        now: Date,
        calendar: Calendar,
        todayDayIdentifier: String
    ) -> Set<MealGroup> {
        var storedDays = storedDeliveredReminderDaysByGroup()
        let scheduled = UserDefaults.standard.dictionary(forKey: scheduledDatesDefaultsKey) as? [String: Date] ?? [:]
        let sent = notifications.map { ($0.request.identifier, $0.date) } + scheduled.filter { $0.value <= now }.map { ($0.key, $0.value) }

        for (identifier, date) in sent {
            guard let mealGroup = mealGroup(forNotificationID: identifier) else { continue }
            let day = Self.dayID(for: date, calendar: calendar)
            storedDays[mealGroup.rawValue] = max(day, storedDays[mealGroup.rawValue] ?? "")
        }

        saveDeliveredReminderDaysByGroup(storedDays)
        return Set(storedDays.filter { $0.value == todayDayIdentifier }.keys.compactMap(MealGroup.init(rawValue:)))
    }

    private func storedDeliveredReminderDaysByGroup() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: deliveredReminderDaysDefaultsKey) as? [String: String] ?? [:]
    }

    private func saveDeliveredReminderDaysByGroup(_ storedDays: [String: String]) {
        UserDefaults.standard.set(storedDays, forKey: deliveredReminderDaysDefaultsKey)
    }

    private func mealGroup(forNotificationID identifier: String) -> MealGroup? {
        Self.reminder(fromNotification: identifier)?.meal
    }

    /// The meal a notification was about, and the day it was for.
    static func reminder(fromNotification identifier: String) -> (meal: MealGroup, day: String)? {
        guard identifier.hasPrefix(notificationPrefix) else { return nil }
        // The day follows the meal: "lunch.2026-12-24".
        let parts = identifier.dropFirst(notificationPrefix.count).split(separator: ".", maxSplits: 1).map(String.init)
        guard let raw = parts.first, let meal = MealGroup(rawValue: raw) else { return nil }
        return (meal, parts.count > 1 ? parts[1] : "")
    }

    private static func dayID(for date: Date, calendar: Calendar) -> String {
        let startOfDay = calendar.startOfDay(for: date)
        let components = calendar.dateComponents([.year, .month, .day], from: startOfDay)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 1,
            components.day ?? 1
        )
    }

    private static func minutesIntoDay(_ date: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }
}
