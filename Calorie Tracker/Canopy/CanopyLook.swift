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

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            if let window, window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style }
        }
    }
}
