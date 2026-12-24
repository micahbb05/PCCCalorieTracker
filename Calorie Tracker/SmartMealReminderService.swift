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
    private static let lookbackDays = 14
    private static let minimumLoggedDays = 4
    private static let minimumFrequency = 0.30
    private static let reminderDelayMinutes = 45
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
        let historyByGroup = historicalFirstLogMinutesByMealGroup(
            now: now,
            calendar: calendar,
            dailyEntryArchive: dailyEntryArchive
        )
        let startOfToday = calendar.startOfDay(for: now)

        var targets: [ReminderTarget] = []
        for group in remindableMealGroups {
            guard let sampleTimes = historyByGroup[group], qualifiesAsUsual(sampleTimes) else { continue }
            let minutes = min(median(sampleTimes) + reminderDelayMinutes, 23 * 60 + 45)

            for offset in 0...daysAhead {
                guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday),
                      let usual = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
                else { continue }

                var fireDate = usual
                if offset == 0 {
                    guard !loggedToday.contains(group), !deliveredToday.contains(group) else { continue }
                    if usual <= now {
                        guard let latest = calendar.date(bySettingHour: 23, minute: 45, second: 0, of: day), now < latest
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

    private static func historicalFirstLogMinutesByMealGroup(
        now: Date,
        calendar: Calendar,
        dailyEntryArchive: [String: [MealEntry]]
    ) -> [MealGroup: [Int]] {
        var historyByGroup: [MealGroup: [Int]] = [:]

        for offset in 1...lookbackDays {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let dayIdentifier = dayID(for: day, calendar: calendar)
            let entries = dailyEntryArchive[dayIdentifier] ?? []
            guard !entries.isEmpty else { continue }

            var firstLogMinutesByGroup: [MealGroup: Int] = [:]
            for entry in entries {
                let minutes = minutesIntoDay(entry.createdAt, calendar: calendar)
                if let existing = firstLogMinutesByGroup[entry.mealGroup] {
                    firstLogMinutesByGroup[entry.mealGroup] = min(existing, minutes)
                } else {
                    firstLogMinutesByGroup[entry.mealGroup] = minutes
                }
            }

            for (group, minutes) in firstLogMinutesByGroup {
                historyByGroup[group, default: []].append(minutes)
            }
        }

        return historyByGroup
    }

    private static func qualifiesAsUsual(_ sampleTimes: [Int]) -> Bool {
        guard sampleTimes.count >= minimumLoggedDays else { return false }
        let frequency = Double(sampleTimes.count) / Double(lookbackDays)
        return frequency >= minimumFrequency
    }

    private func notificationID(for target: ReminderTarget) -> String {
        "\(Self.notificationPrefix)\(target.mealGroup.rawValue).\(target.dayIdentifier)"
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

    private static func median(_ values: [Int]) -> Int {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}
