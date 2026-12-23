import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// Swiping down anywhere closes the keyboard and nothing else. A sheet can't be swiped closed until its keyboard
/// is gone, except from the top of one marked `closesFromTopWhileTyping()`.
///
/// This covers every screen, so views need no keyboard gestures or `interactiveDismissDisabled` of their own.
final class KeyboardSwipeDismissal: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardSwipeDismissal()

    /// How far down from a sheet's top edge a swipe still belongs to the sheet: its grabber and title.
    private static let sheetTopHeight: CGFloat = 56

    private var isKeyboardVisible = false

    func start() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillShow() {
        isKeyboardVisible = true
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            guard let window = scene.keyWindow,
                  window.gestureRecognizers?.contains(where: { $0 is KeyboardSwipeRecognizer }) != true else { continue }
            let recognizer = KeyboardSwipeRecognizer(target: self, action: #selector(swiped))
            recognizer.maximumNumberOfTouches = 1
            recognizer.delegate = self
            window.addGestureRecognizer(recognizer)
            let hold = SheetHoldRecognizer(target: nil, action: nil)
            hold.cancelsTouchesInView = false
            hold.delaysTouchesEnded = false
            hold.delegate = self
            window.addGestureRecognizer(hold)
        }
    }

    @objc private func keyboardWillHide() {
        isKeyboardVisible = false
    }

    @objc private func swiped(_ recognizer: KeyboardSwipeRecognizer) {
        guard recognizer.state == .began, !recognizer.startedInScrolledText else { return }
        recognizer.view?.endEditing(true)
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard isKeyboardVisible else { return false }
        if let sheet = topSheet(in: recognizer.view)?.view, touch.location(in: sheet).y < Self.sheetTopHeight,
           sheet.contains(TopSwipeMarker.self) {
            return false
        }
        guard let recognizer = recognizer as? KeyboardSwipeRecognizer else { return true }
        // Long notes still scroll back up under the finger while typing.
        let textView = touch.view?.enclosing(UITextView.self)
        recognizer.startedInTextView = textView != nil
        recognizer.startedInScrolledText = textView.map {
            $0.isScrollEnabled && $0.contentOffset.y > -$0.adjustedContentInset.top + 1
        } ?? false
        return true
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? KeyboardSwipeRecognizer else { return true }
        let velocity = pan.velocity(in: pan.view)
        return velocity.y > abs(velocity.x)
    }

    /// Lists keep scrolling under the swipe.
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        other.isScrollViewPan
    }

    /// The sheet's own drag waits for the hold, which lasts as long as the finger is down.
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        guard recognizer is SheetHoldRecognizer, other is UIPanGestureRecognizer, !other.isScrollViewPan,
              let dragged = other.view, let sheet = topSheet(in: recognizer.view) else { return false }
        return sheet.view.isDescendant(of: dragged)
    }

    // MARK: - Sheets

    private func topSheet(in view: UIView?) -> UIViewController? {
        var top = (view as? UIWindow)?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        guard let top, top.presentingViewController != nil,
              top.presentationController is UISheetPresentationController else { return nil }
        return top
    }
}

/// Keeps a sheet from moving for a whole touch that began with the keyboard open, whichever way the finger goes
/// and even once the keyboard has closed. It never moves anything or gets in the way of other gestures.
private final class SheetHoldRecognizer: UIGestureRecognizer {
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true { state = .ended }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

extension View {
    /// Lets this sheet be swiped closed from its top edge while the keyboard is open.
    func closesFromTopWhileTyping() -> some View {
        background(TopSwipeMarker.Host().accessibilityHidden(true))
    }
}

private final class TopSwipeMarker: UIView {
    struct Host: UIViewRepresentable {
        func makeUIView(context: Context) -> TopSwipeMarker {
            let view = TopSwipeMarker()
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: TopSwipeMarker, context: Context) {}
    }
}

private final class KeyboardSwipeRecognizer: UIPanGestureRecognizer {
    private static let swipeDistance: CGFloat = 10

    var startedInTextView = false
    var startedInScrolledText = false
    private var start: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        start = touches.first?.location(in: view)
    }

    /// Selected text in a field holds back every other gesture, so there the swipe is read from the finger itself.
    /// Long notes are left out: dragging a selection down through their lines is not a swipe.
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard !startedInTextView, let start, let end = touches.first?.location(in: view) else { return }
        let (x, y) = (end.x - start.x, end.y - start.y)
        guard hypot(x, y) >= Self.swipeDistance else { return }
        self.start = nil
        if y > abs(x) { view?.endEditing(true) }
    }

    override func reset() {
        super.reset()
        start = nil
    }

    /// A press that began on a button or row must not stop the swipe. Moving the cursor or a text selection does.
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool {
        other.view?.enclosing(UITextView.self) != nil && !other.isScrollViewPan
    }
}

private extension UIGestureRecognizer {
    var isScrollViewPan: Bool {
        (view as? UIScrollView)?.panGestureRecognizer === self
    }
}

private extension UIView {
    func contains<T: UIView>(_ type: T.Type) -> Bool {
        self is T || subviews.contains { $0.contains(type) }
    }

    func enclosing<T: UIView>(_ type: T.Type) -> T? {
        var view: UIView? = self
        while let current = view {
            if let match = current as? T { return match }
            view = current.superview
        }
        return nil
    }
}
