import SwiftUI
import UIKit

/// Calls `action` once, when the sheet it sits in has finished sliding in (#241, review of #248). SwiftUI has no
/// signal for the end of a sheet's presentation (`onAppear` and `task` run while it is still moving), so this is the
/// small UIKit bridge plan decision #37 allows where SwiftUI cannot: an empty view controller that SwiftUI adds as a
/// child of the sheet's hosting controller, whose `viewDidAppear` UIKit calls when the presentation transition has
/// ended. If a transition is still running at that point, the action waits for its completion.
///
/// Cancellation: an appearance that is cancelled (the transition's context says so) or a sheet that goes away before
/// the end never calls the action, and the action is called at most once.
///
/// ⚠ The appearance callbacks reaching a representable's view controller inside a SwiftUI sheet were seen in the
/// simulator (iOS 27.2) only.
struct PresentationCompletion: UIViewControllerRepresentable {
    let action: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller(action: action) }

    func updateUIViewController(_ controller: Controller, context: Context) { controller.action = action }

    final class Controller: UIViewController {
        var action: () -> Void
        /// True once the action has run or can no longer run (the sheet went away first).
        private var finished = false

        init(action: @escaping () -> Void) {
            self.action = action
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

        override func loadView() {
            // Nothing to draw, tap or read: an empty, transparent view.
            let view = UIView()
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            view.accessibilityElementsHidden = true
            self.view = view
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !finished else { return }
            if let coordinator = transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] context in
                    if !context.isCancelled { self?.finish() }
                }
            } else {
                finish()
            }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            // Gone before the end: a late completion must not move the focus into a sheet that is not there.
            finished = true
        }

        private func finish() {
            guard !finished else { return }
            finished = true
            action()
        }
    }
}
