import ObjectiveC
import SwiftUI
import UIKit

extension EnvironmentValues {
    /// Set by a screen inside a `CanopySheet` when closing it would lose something.
    @Entry var canopyHasUnsavedChanges: Binding<Bool> = .constant(false)
}

extension View {
    /// Tells the `CanopySheet` around this screen to ask before it is closed.
    func canopyUnsavedChanges(_ hasChanges: Bool) -> some View {
        modifier(CanopyUnsavedChanges(hasChanges: hasChanges))
    }

    /// Runs when someone tries to swipe away a sheet that `interactiveDismissDisabled` is holding open.
    func onBlockedSheetSwipe(perform action: @escaping () -> Void) -> some View {
        background(SheetSwipeWatcher(onBlocked: action).accessibilityHidden(true))
    }
}

private struct CanopyUnsavedChanges: ViewModifier {
    let hasChanges: Bool
    @Environment(\.canopyHasUnsavedChanges) private var reported

    func body(content: Content) -> some View {
        content.onChange(of: hasChanges, initial: true) { _, new in reported.wrappedValue = new }
    }
}

/// SwiftUI can hold a sheet open but doesn't say when a swipe was refused. UIKit does, through the sheet's delegate.
private struct SheetSwipeWatcher: UIViewControllerRepresentable {
    let onBlocked: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onBlocked = onBlocked
        controller.watch()
    }

    final class Controller: UIViewController {
        private static var relayKey: UInt8 = 0

        var onBlocked: () -> Void = {}

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            watch()
        }

        /// Puts a relay in front of SwiftUI's own delegate. Safe to call again, in case SwiftUI has set its own back.
        func watch() {
            var top: UIViewController = self
            while let parent = top.parent { top = parent }
            guard top !== self, top.presentingViewController != nil,
                  let sheet = top.presentationController as? UISheetPresentationController else { return }
            if let relay = sheet.delegate as? SheetDelegateRelay {
                relay.onBlocked = { [weak self] in self?.onBlocked() }
                return
            }
            let relay = SheetDelegateRelay()
            relay.original = sheet.delegate as? NSObject
            relay.onBlocked = { [weak self] in self?.onBlocked() }
            // The sheet holds its delegate weakly, and SwiftUI must hear about the dismissal to the very end.
            objc_setAssociatedObject(sheet, &Self.relayKey, relay, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            sheet.delegate = relay
        }
    }
}

/// Listens for refused swipes and passes everything on to the delegate it stands in for.
private final class SheetDelegateRelay: NSObject, UISheetPresentationControllerDelegate {
    nonisolated(unsafe) weak var original: NSObject?
    var onBlocked: () -> Void = {}

    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        (original as? UIAdaptivePresentationControllerDelegate)?
            .presentationControllerDidAttemptToDismiss?(presentationController)
        onBlocked()
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        if let original, original.responds(to: selector) { return original }
        return super.forwardingTarget(for: selector)
    }
}
