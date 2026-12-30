import SwiftUI
import WidgetKit

extension CanopyThemeStore {
    private static var sharing: Task<Void, Never>?

    /// Tells the widgets, the Watch and iCloud about a pick, once the screen has changed. Trying several themes in a
    /// row tells them once.
    func shareSoon() {
        Self.sharing?.cancel()
        Self.sharing = Task {
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }
            share()
            WidgetCenter.shared.reloadAllTimelines()
            WatchAppSyncService.shared.themeChanged()
        }
    }
}

extension View {
    /// Light, dark or the phone's own, as picked in Settings.
    func canopyPickedAppearance() -> some View {
        background { CanopyWindowAppearance(style: CanopyThemeStore.shared.appearance.style).accessibilityHidden(true) }
    }
}

extension CanopyAppearance {
    fileprivate var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Set on the window, so sheets, menus and the keyboard follow too.
private struct CanopyWindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.style = style
        view.apply()
    }

    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified
        /// The look the app had when it was left, kept until it is opened again. iOS otherwise draws it in light and in
        /// dark each time, to have a picture of both, and the light one could flash on a dark phone.
        private var leftStyle: UIUserInterfaceStyle?

        override init(frame: CGRect) {
            super.init(frame: frame)
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(sceneLeft), name: UIScene.didEnterBackgroundNotification, object: nil)
            center.addObserver(self, selector: #selector(sceneReturns), name: UIScene.willEnterForegroundNotification, object: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        @objc private func sceneLeft(_ notification: Notification) {
            guard let window, notification.object as? UIScene === window.windowScene else { return }
            leftStyle = window.traitCollection.userInterfaceStyle
            apply(fades: false)
        }

        @objc private func sceneReturns(_ notification: Notification) {
            guard let window, notification.object as? UIScene === window.windowScene else { return }
            leftStyle = nil
            apply(fades: false)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private weak var fadingSnapshot: UIView?

        func apply(fades: Bool = true) {
            let style = leftStyle ?? style
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            // Fade the previous frame as a whole so dynamic colors and the picker
            // can settle together underneath. Skip initial setup and Reduce Motion.
            let snapshot = fades && window.isKeyWindow && !UIAccessibility.isReduceMotionEnabled
                ? window.snapshotView(afterScreenUpdates: false) : nil
            fadingSnapshot?.removeFromSuperview()
            if let snapshot {
                snapshot.frame = window.bounds
                snapshot.isUserInteractionEnabled = false
                snapshot.accessibilityElementsHidden = true
                window.addSubview(snapshot)
                fadingSnapshot = snapshot
            }
            UIView.performWithoutAnimation {
                window.overrideUserInterfaceStyle = style
            }
            guard let snapshot else { return }
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                snapshot.alpha = 0
            } completion: { _ in
                snapshot.removeFromSuperview()
            }
        }
    }
}
