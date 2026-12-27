import SwiftUI
import UIKit

enum AppIconChoice: String, CaseIterable, Identifiable {
    case standard  // follows the active theme, in Canopy and in the old interface
    case pink      // always pink, persists through theme changes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return AppUI.isCanopy ? "Matches theme" : "Standard"
        case .pink:     return AppUI.isCanopy ? "Pink plate" : "Pink"
        }
    }

    /// The alternate icon name to request from UIApplication for the given theme.
    func alternateIconName(for themeRaw: String) -> String? {
        switch self {
        case .standard:
            // Blue's icon is the primary one in Canopy builds (APP_ICON_canopy in the build settings).
            if AppUI.isCanopy {
                let theme = CanopyThemeStore.shared.theme
                return theme == .blue ? nil : "AppIconTheme\(theme.title)"
            }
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

    static func apply(_ choice: AppIconChoice, themeRaw: String) {
        let desired = choice.alternateIconName(for: themeRaw)
        DispatchQueue.main.async {
            enqueue(desiredIconName: desired)
        }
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
        guard UIApplication.shared.supportsAlternateIcons else { return }
        guard isForegroundActive() else {
            scheduleRetry(after: 0.5)
            return
        }
        guard !isApplying else { return }

        let desired = pendingDesiredIconName
        guard UIApplication.shared.alternateIconName != desired else { return }

        isApplying = true
        UIApplication.shared.setAlternateIconName(desired) { error in
            DispatchQueue.main.async {
                isApplying = false
                let iconKey = desired ?? "__PRIMARY__"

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

                if UIApplication.shared.alternateIconName != pendingDesiredIconName {
                    applyPendingIfNeeded()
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
