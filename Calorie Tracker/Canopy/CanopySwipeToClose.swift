import SwiftUI

extension View {
    /// For a page that grows out of a button. iOS lets those be dragged down to close, but misses swipes while the page
    /// is still opening, which goes on for about a second after it fills the screen, and quick flicks at any time.
    /// This catches both and leaves the rest to iOS.
    func canopySwipeToClose(isAllowed: Bool = true) -> some View {
        interactiveDismissDisabled(!isAllowed).modifier(CanopySwipeToClose(isAllowed: isAllowed))
    }
}

private struct CanopySwipeToClose: ViewModifier {
    let isAllowed: Bool
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.background { CanopySwipeCatcher(isAllowed: isAllowed) { dismiss() }.accessibilityHidden(true) }
    }
}

private struct CanopySwipeCatcher: UIViewControllerRepresentable {
    let isAllowed: Bool
    let onSwipe: () -> Void

    func makeUIViewController(context: Context) -> Catcher { Catcher() }

    func updateUIViewController(_ catcher: Catcher, context: Context) {
        catcher.isAllowed = isAllowed
        catcher.onSwipe = onSwipe
    }

    final class Catcher: UIViewController, UIGestureRecognizerDelegate {
        var isAllowed = true
        var onSwipe: () -> Void = {}
        private var pan: UIPanGestureRecognizer?
        private var hasSettled = false
        private var startedWhileOpening = false
        private var start = CGPoint.zero

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            guard pan == nil, let window = view.window else { return }
            // On the window, because the page itself gets no touches until it settles.
            let pan = UIPanGestureRecognizer(target: self, action: #selector(swiped))
            pan.delegate = self
            pan.cancelsTouchesInView = false
            pan.maximumNumberOfTouches = 1
            window.addGestureRecognizer(pan)
            self.pan = pan
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            hasSettled = true
        }

        /// Also called as iOS starts following a drag of its own. The page appears again if that drag is let go.
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            stop()
        }

        @objc private func swiped(_ pan: UIPanGestureRecognizer) {
            // From where the finger landed: a swipe made while the app was busy opening the page can arrive all at once,
            // which the pan's own count starts too late for.
            let end = pan.location(in: nil)
            let down = end.y - start.y
            guard isAllowed, down > 60, down > abs(end.x - start.x) * 1.5 else { return }
            let isFlick = pan.state == .ended && pan.velocity(in: nil).y > 500
            guard isFlick || (startedWhileOpening && pan.state != .cancelled) else { return }
            stop()
            onSwipe()
        }

        private func stop() {
            guard let pan else { return }
            self.pan = nil
            pan.isEnabled = false
            pan.view?.removeGestureRecognizer(pan)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            startedWhileOpening = !hasSettled
            start = touch.location(in: nil)
            guard hasSettled else { return true }
            // Not in a sheet over the page.
            var page: UIViewController = self
            while let parent = page.parent { page = parent }
            return page.presentedViewController == nil && touch.view?.isDescendant(of: page.view) == true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}
