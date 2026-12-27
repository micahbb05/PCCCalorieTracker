import SwiftUI
import UIKit

enum AppIconChoice: String, CaseIterable, Identifiable {
    case standard  // follows active theme: Ember → primary, Slate → slate
    case pink      // always pink, persists through theme changes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .pink:     return "Pink"
        }
    }

    /// The alternate icon name to request from UIApplication for the given theme.
    func alternateIconName(for themeRaw: String) -> String? {
        // Canopy's icon only follows its theme. Blue's is the primary one (APP_ICON_canopy in the build settings).
        if AppUI.isCanopy {
            let theme = CanopyThemeStore.shared.theme
            return theme == .blue ? nil : "AppIconTheme\(theme.title)"
        }
        switch self {
        case .standard:
            // Ember uses the primary AppIcon. Blueprint uses the slate alternate.
            return themeRaw == AppThemeStyle.blueprint.rawValue ? "AppIconSlate" : nil
        case .pink:
            return "AppIconPink"
        }
    }
}

enum AppIconManager {
    @MainActor private static var pendingDesiredIconName: String?
    @MainActor private static var applyWorkItem: DispatchWorkItem?
    @MainActor private static var activationObserver: NSObjectProtocol?
    @MainActor private static var sceneActivationObserver: NSObjectProtocol?
    @MainActor private static var isApplying = false
    @MainActor private static var retryCountByIconKey: [String: Int] = [:]
    private static let debounceDelay: TimeInterval = 0.20
    private static let maxRetryCount = 8
    private static let maxRetryCountWhileLeaving = 3
    /// The page where themes are picked is open. iOS shows an alert after every icon change, so the icon waits until
    /// the page or the app is left.
    @MainActor static var isPickingTheme = false
    /// Setup or What's new is open. The icon waits for the end of it, even if the app is left partway.
    @MainActor static var isInSetup = false
    /// Keeps the app running after it is left, until the icon has changed.
    @MainActor private static var leavingTask = UIBackgroundTaskIdentifier.invalid

    static func apply(_ choice: AppIconChoice, themeRaw: String) {
        DispatchQueue.main.async {
            guard !isPickingTheme, !isInSetup else { return }
            enqueue(desiredIconName: choice.alternateIconName(for: themeRaw))
        }
    }

    /// For when the app goes to the background, with the theme page possibly still open. If iOS refuses the change
    /// there, it happens when the app is opened again.
    @MainActor
    static func applyOnLeaving(_ choice: AppIconChoice, themeRaw: String) {
        guard !isInSetup else { return }
        let desired = choice.alternateIconName(for: themeRaw)
        guard UIApplication.shared.supportsAlternateIcons, UIApplication.shared.alternateIconName != desired else { return }
        ensureActivationObservers()
        pendingDesiredIconName = desired
        if leavingTask == .invalid {
            leavingTask = UIApplication.shared.beginBackgroundTask(withName: "App icon") {
                MainActor.assumeIsolated { endLeavingTask() }
            }
        }
        applyWorkItem?.cancel()
        applyPendingIfNeeded()
    }

    @MainActor
    private static func endLeavingTask() {
        guard leavingTask != .invalid else { return }
        let task = leavingTask
        leavingTask = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }

    @MainActor
    private static func enqueue(desiredIconName: String?) {
        ensureActivationObservers()
        if pendingDesiredIconName == desiredIconName, (isApplying || applyWorkItem != nil) {
            return
        }
        pendingDesiredIconName = desiredIconName
        applyWorkItem?.cancel()

        let work = DispatchWorkItem {
            applyPendingIfNeeded()
        }
        applyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounceDelay, execute: work)
    }

    @MainActor
    private static func applyPendingIfNeeded() {
        applyWorkItem = nil
        // Asked for just before setup opened. It's asked for again when setup closes.
        guard !isInSetup else { return }
        guard UIApplication.shared.supportsAlternateIcons else { return }
        guard isForegroundActive() || leavingTask != .invalid else {
            scheduleRetry(after: 0.5)
            return
        }
        guard !isApplying else { return }

        let desired = pendingDesiredIconName
        guard UIApplication.shared.alternateIconName != desired else {
            endLeavingTask()
            return
        }

        isApplying = true
        UIApplication.shared.setAlternateIconName(desired) { error in
            DispatchQueue.main.async {
                isApplying = false
                let iconKey = desired ?? "__PRIMARY__"

                let maxRetryCount = leavingTask == .invalid ? maxRetryCount : maxRetryCountWhileLeaving
                if let error, shouldRetry(error), (retryCountByIconKey[iconKey] ?? 0) < maxRetryCount {
                    retryCountByIconKey[iconKey, default: 0] += 1
                    let retryIndex = retryCountByIconKey[iconKey] ?? 1
                    let delay = min(pow(2.0, Double(max(retryIndex - 1, 0))) * 0.5, 8.0)
                    scheduleRetry(after: delay)
                    return
                }

                retryCountByIconKey[iconKey] = 0

#if DEBUG
                if let error {
                    print("AppIconManager failed to apply icon \(desired ?? "primary"): \(error.localizedDescription)")
                }
#endif

                // Only for another icon asked for in the meantime. Trying the same one again would never end if iOS keeps
                // refusing it; that waits until the app is next opened.
                if pendingDesiredIconName != desired {
                    applyPendingIfNeeded()
                } else {
                    endLeavingTask()
                }
            }
        }
    }

    @MainActor
    private static func ensureActivationObservers() {
        if activationObserver == nil {
            activationObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { _ in
                Task { @MainActor in
                    applyPendingIfNeeded()
                }
            }
        }
        if sceneActivationObserver == nil {
            sceneActivationObserver = NotificationCenter.default.addObserver(
                forName: UIScene.didActivateNotification,
                object: nil,
                queue: .main
            ) { _ in
                Task { @MainActor in
                    applyPendingIfNeeded()
                }
            }
        }
    }

    @MainActor
    private static func isForegroundActive() -> Bool {
        guard UIApplication.shared.applicationState == .active else { return false }
        return UIApplication.shared.connectedScenes.contains { scene in
            scene.activationState == .foregroundActive
        }
    }

    @MainActor
    private static func scheduleRetry(after delay: TimeInterval) {
        applyWorkItem?.cancel()
        let work = DispatchWorkItem {
            applyPendingIfNeeded()
        }
        applyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func shouldRetry(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == EAGAIN {
            return true
        }
        if nsError.domain == "UIApplicationErrorDomain" {
            return true
        }
        return nsError.localizedDescription.localizedCaseInsensitiveContains("resource temporarily unavailable")
            || nsError.localizedDescription.localizedCaseInsensitiveContains("not active")
            || nsError.localizedDescription.localizedCaseInsensitiveContains("not in foreground")
    }
}
