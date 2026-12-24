import SwiftUI
import UIKit

/// Follows one finger over a whole screen (moving between the tabs, dragging Stories down). SwiftUI's own
/// drag gesture either stops the lists under it from scrolling or gets cancelled by them; UIKit's lets the
/// screen decide, once, when the finger starts to move, whose drag it is.
///
/// Put it in the `background` of the screen's outermost view. It hears every touch on that screen, never
/// those on something presented over it.
struct PanWatcher: UIViewRepresentable {
    /// The finger just started to move. False: not mine, whatever is under the finger gets it.
    var begins: @MainActor (PanStart) -> Bool
    /// How far it is from where it started.
    var moves: @MainActor (CGPoint) -> Void
    /// It let go, with this speed (points per second); nil: something else took over.
    var ends: @MainActor (_ moved: CGPoint, _ speed: CGPoint?) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor(context.coordinator) }

    func updateUIView(_ view: Anchor, context: Context) { context.coordinator.watcher = self }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Puts the recognizer on the whole screen it's in, and takes it off again.
    final class Anchor: UIView {
        private let coordinator: Coordinator

        init(_ coordinator: Coordinator) {
            self.coordinator = coordinator
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            let pan = coordinator.pan
            pan.view?.removeGestureRecognizer(pan)
            if window != nil { outermostView?.addGestureRecognizer(pan) } else { coordinator.lostTheScreen() }
        }

        /// The outermost view controller this is in: the app's, or the one presented.
        private var outermostView: UIView? {
            var next: UIResponder? = self
            while let here = next {
                if let controller = here as? UIViewController, controller.parent == nil { return controller.view }
                next = here.next
            }
            return nil
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var watcher: PanWatcher
        let pan = UIPanGestureRecognizer()
        private weak var touched: UIView?
        /// Between the first move and the end, which is told exactly once.
        private var isFollowing = false

        init(_ watcher: PanWatcher) {
            self.watcher = watcher
            super.init()
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            pan.addTarget(self, action: #selector(drag))
        }

        @objc private func drag() {
            let moved = pan.translation(in: pan.view)
            // It took a few points to be sure: the screen starts moving from here.
            if pan.state == .began { pan.setTranslation(.zero, in: pan.view) }
            follow(pan.state, moved: moved, speed: pan.velocity(in: pan.view))
        }

        func follow(_ state: UIGestureRecognizer.State, moved: CGPoint, speed: CGPoint) {
            switch state {
            case .began:
                isFollowing = true
                watcher.moves(.zero)
            case .changed where isFollowing: watcher.moves(moved)
            case .ended, .cancelled, .failed: end(moved, speed: state == .ended ? speed : nil)
            default: break
            }
        }

        private func end(_ moved: CGPoint, speed: CGPoint?) {
            guard isFollowing else { return }
            isFollowing = false
            watcher.ends(moved, speed)
        }

        /// The finger's end may never come any more. Not at once: SwiftUI is in the middle of taking the view away.
        func lostTheScreen() {
            DispatchQueue.main.async { self.end(.zero, speed: nil) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touched = touch.view
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            var way = pan.translation(in: pan.view)
            if way == .zero { way = pan.velocity(in: pan.view) }
            return watcher.begins(PanStart(way: way, touched: touched, point: pan.location(in: nil), window: pan.view?.window))
        }

        /// A list under the finger waits those few points until it's known whose drag this is.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}

/// A finger that just started to move, and what's under it.
@MainActor
struct PanStart {
    /// The first few points.
    var way: CGPoint
    var touched: UIView?
    /// Where the finger is, in the window.
    var point: CGPoint
    var window: UIWindow?

    var isSideways: Bool { abs(way.x) > 1.2 * abs(way.y) }
    var isDown: Bool { way.y > 1.2 * abs(way.x) }

    /// What's under the finger, from the inside out.
    private var under: [UIResponder] {
        var all: [UIResponder] = [], next: UIResponder? = touched
        while let here = next {
            all.append(here)
            next = here.next
        }
        return all
    }

    /// In a row that scrolls sideways itself.
    var isOnSidewaysScroller: Bool {
        under.contains { ($0 as? UIScrollView).map { $0.contentSize.width > $0.bounds.width + 1 } ?? false }
    }

    /// In a list that still has something above.
    var isOnScrolledList: Bool {
        under.contains { ($0 as? UIScrollView).map { $0.contentOffset.y > -$0.adjustedContentInset.top + 1 } ?? false }
    }

    /// In a text field, where dragging moves the cursor.
    var isInTextField: Bool { under.contains { $0 is UITextField || $0 is UITextView } }

    /// On a screen opened from another: sideways is for going back.
    var isOnPushedScreen: Bool {
        under.contains { ($0 as? UINavigationController).map { $0.viewControllers.count > 1 } ?? false }
    }

    func isInside(_ view: UIView) -> Bool {
        window != nil && view.window === window && view.bounds.contains(view.convert(point, from: nil))
    }
}
