//
//  Calorie_TrackerApp.swift
//  Calorie Tracker
//
//  Created by Micah Bockisch on 2/27/26.
//

import SwiftUI
import UIKit
import BackgroundTasks
import AppIntents
import UserNotifications
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private let menuRefreshTaskIdentifier = "Micah.Calorie-Tracker.refreshMenu"

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        registerBackgroundTasks()
        KeyboardSwipeDismissal.shared.start()
        FirebaseBootstrap.configureIfAvailable()
        FoodListPush.shared.start()
        UNUserNotificationCenter.current().delegate = self
        CanopyCooking.shared.connectActivity()
        application.registerForRemoteNotifications()
        application.setMinimumBackgroundFetchInterval(UIApplication.backgroundFetchIntervalMinimum)
        HealthKitBackgroundObserver.shared.start()
        // Ready early, because food logged on the Watch can open the app in the background.
        _ = WatchAppSyncService.shared
        Task(priority: .utility) {
            _ = await BackgroundWidgetRefreshService.shared.refreshSnapshot()
        }
        scheduleMenuRefreshForNextMidnight()
        return true
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        if AppCloudSyncService.isAppStateChangeNotification(userInfo: userInfo) {
            let delivery = CloudSyncPushDelivery(completion: completionHandler)
            NotificationCenter.default.post(name: .cloudKitAppStateDidChange, object: delivery)
            delivery.startTimeout()
        } else if let version = CommonFoodsUpdate.pushedVersion(in: userInfo) {
            let delivery = CloudSyncPushDelivery(completion: completionHandler)
            delivery.startTimeout()
            Task {
                do {
                    delivery.finish(try await CommonFoodsUpdate.refresh.run(expecting: version) ? .newData : .noData)
                } catch {
                    delivery.finish(.failed)
                }
            }
        } else {
            completionHandler(.noData)
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        FoodListPush.shared.registered(with: deviceToken)
    }

    func application(
        _ application: UIApplication,
        performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task {
            async let didUpdateMenus = AppMenuPreloadService.shared.preloadTodayMenus()
            async let didUpdateWidget = BackgroundWidgetRefreshService.shared.refreshSnapshot()
            let menusUpdated = await didUpdateMenus
            let widgetUpdated = await didUpdateWidget
            completionHandler(menusUpdated || widgetUpdated ? .newData : .noData)
        }
    }

    /// iOS finished uploads while the app was suspended or closed.
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        AIJobManager.shared.handleBackgroundEvents(identifier: identifier, completion: completionHandler)
    }

    /// A cooking timer also rings while the app is open. Everything else stays quiet then, as before.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(CanopyCooking.isTimer(notification: notification.request.identifier) ? [.banner, .list, .sound] : [])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let jobID = AIJobManager.jobID(fromNotification: response.notification.request.identifier) {
            AIJobManager.shared.requestedReviewID = jobID
        } else if let reminder = SmartMealReminderService.reminder(fromNotification: response.notification.request.identifier) {
            AddOptionsShortcutRouter.requestAdd(to: reminder.meal, on: reminder.day)
        }
        completionHandler()
    }

    private func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: menuRefreshTaskIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handleMenuRefresh(task: refreshTask)
        }
    }

    private func handleMenuRefresh(task: BGAppRefreshTask) {
        scheduleMenuRefreshForNextMidnight()

        let work = Task(priority: .utility) { () -> Bool in
            // Widget first: it's quick, and the menu download may run out of time.
            _ = await BackgroundWidgetRefreshService.shared.refreshSnapshot()
            return await AppMenuPreloadService.shared.preloadTodayMenus()
        }

        task.expirationHandler = {
            work.cancel()
        }

        Task { @MainActor in
            let success = (await work.value) && !work.isCancelled
            task.setTaskCompleted(success: success)
        }
    }

    private func scheduleMenuRefreshForNextMidnight() {
        let request = BGAppRefreshTaskRequest(identifier: menuRefreshTaskIdentifier)
        request.earliestBeginDate = nextLocalMidnight()
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Best-effort scheduling; iOS may reject if disabled or too many pending requests.
        }
    }

    private func nextLocalMidnight(now: Date = Date()) -> Date {
        let cal = Calendar.autoupdatingCurrent
        let startOfToday = cal.startOfDay(for: now)
        return cal.date(byAdding: .day, value: 1, to: startOfToday) ?? now.addingTimeInterval(60 * 60 * 24)
    }
}

@main
struct Calorie_TrackerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("appThemeStyle") private var appThemeStyleRaw: String = AppThemeStyle.ember.rawValue

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FRESH_START"] != nil { PersistentAppStateStore.eraseForTests() }
        #endif
        AppTheme.applyControlAppearance(style: AppThemeStyle.active)
        CalorieTrackerShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(AppUI.isCanopy ? nil : .dark)
                .modifier(AppTint(style: appThemeStyleRaw))
                .onAppear {
                    AppTheme.applyControlAppearance(style: AppThemeStyle(rawValue: appThemeStyleRaw) ?? .ember)
                }
                .onChange(of: appThemeStyleRaw) { _, newValue in
                    AppTheme.applyControlAppearance(style: AppThemeStyle(rawValue: newValue) ?? .ember)
                }
        }
    }
}

/// Reads the theme's color apart from the app's body: a new color there would make `ContentView` again, which reads
/// the whole saved history.
private struct AppTint: ViewModifier {
    let style: String

    func body(content: Content) -> some View {
        content.tint(
            AppUI.isCanopy ? Canopy.accent
                : style == AppThemeStyle.blueprint.rawValue ? Color(red: 0.20, green: 0.50, blue: 0.98)
                : Color(red: 0.722, green: 0.573, blue: 0.290)
        )
    }
}
