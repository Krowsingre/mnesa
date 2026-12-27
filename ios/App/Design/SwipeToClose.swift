import SwiftUI
import UIKit

/// Follows a finger that pulls a sheet down from the top of its content. Placed behind the content of a scroll view.
/// Further down the content, or while typing, the same movement scrolls or puts the keyboard away as before.
struct SwipeToClose: UIViewRepresentable {
    var isEnabled: Bool
    var moved: (CGFloat) -> Void
    /// The distance, and where the finger's speed would carry it.
    var ended: (_ distance: CGFloat, _ predicted: CGFloat) -> Void

    func makeUIView(context: Context) -> PullView { PullView() }

    func updateUIView(_ view: PullView, context: Context) {
        view.isEnabled = isEnabled
        view.moved = moved
        view.ended = ended
    }

    final class PullView: UIView, UIGestureRecognizerDelegate {
        var isEnabled = true
        var moved: (CGFloat) -> Void = { _ in }
        var ended: (CGFloat, CGFloat) -> Void = { _, _ in }
        private var lastMove = 0.0
        private weak var scrollView: UIScrollView?
        private lazy var pull: UIPanGestureRecognizer = {
            let result = UIPanGestureRecognizer(target: self, action: #selector(pulled))
            result.maximumNumberOfTouches = 1
            result.delegate = self
            return result
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            scrollView?.removeGestureRecognizer(pull)
            guard window != nil else { return }
            var parent = superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            scrollView = parent as? UIScrollView
            scrollView?.addGestureRecognizer(pull)
        }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard recognizer === pull else { return super.gestureRecognizerShouldBegin(recognizer) }
            guard isEnabled, let scrollView else { return false }
            let speed = pull.velocity(in: nil)
            return speed.y > abs(speed.x) && scrollView.contentOffset.y <= 0.5 - scrollView.adjustedContentInset.top
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other === scrollView?.panGestureRecognizer
        }

        @objc private func pulled() {
            // Measured in the window, because the sheet moves along.
            let distance = max(0, pull.translation(in: nil).y)
            switch pull.state {
            case .began:
                // This touch moves the sheet, not its content.
                scrollView?.panGestureRecognizer.isEnabled = false
                scrollView?.panGestureRecognizer.isEnabled = true
                lastMove = CACurrentMediaTime()
                moved(distance)
            case .changed:
                lastMove = CACurrentMediaTime()
                moved(distance)
            case .ended:
                // A finger that rested before it let go has no speed left, but iOS still reports the last one.
                let speed = CACurrentMediaTime() - lastMove < 0.1 ? pull.velocity(in: nil).y : 0
                ended(distance, distance + speed * 0.2)
            case .cancelled, .failed: ended(0, 0)
            default: break
            }
        }
    }
}
