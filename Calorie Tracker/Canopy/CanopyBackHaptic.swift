import SwiftUI
import UIKit

extension View {
    /// The same tap as the arrows between days, when the back button leaves this page. The system draws that button, and
    /// replacing it would lose the swipe back, so this watches the page leave instead. A swipe gives no tap.
    func canopyBackHaptic(_ tap: @escaping () -> Void = Haptics.selection) -> some View {
        background(PopWatcher(onBack: tap).accessibilityHidden(true))
    }
}

private struct PopWatcher: UIViewControllerRepresentable {
    let onBack: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.onBack = onBack }

    final class Controller: UIViewController {
        var onBack: () -> Void = {}

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            var page: UIViewController = self
            while let parent = page.parent, !(parent is UINavigationController) { page = parent }
            // Not when going deeper, closing the sheet around it or switching tabs.
            guard page.parent is UINavigationController, page.isMovingFromParent,
                  page.transitionCoordinator?.isInteractive != true else { return }
            onBack()
        }
    }
}
