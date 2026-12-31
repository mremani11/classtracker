import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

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
        let pan = FingerPan()
        private weak var touched: UIView?
        /// Between the first move and the end, which is told exactly once.
        private var isFollowing = false
        /// This drag is mine, and I haven't heard of it moving yet.
        private var isAllowed = false
        /// What the finger moved before the screen did.
        private var slack = CGPoint.zero
        private static let slack: CGFloat = 10
        /// Whether a finger of this drag is still on the glass, whatever the recognizer says.
        var isFingerDown: @MainActor () -> Bool = { false }
        private var watch: Task<Void, Never>?

        init(_ watcher: PanWatcher) {
            self.watcher = watcher
            super.init()
            isFingerDown = { [weak pan] in pan?.isFingerDown ?? false }
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            pan.addTarget(self, action: #selector(drag))
        }

        @objc private func drag() {
            follow(pan.state, moved: pan.path.moved, speed: pan.velocity(in: pan.view))
        }

        /// `moved`: from where the finger came down. All of it counts for where the drag ends. On a busy phone the
        /// first thing heard can be a finger that's already far, or even gone: then this starts from there.
        func follow(_ state: UIGestureRecognizer.State, moved: CGPoint, speed: CGPoint) {
            switch state {
            case .began, .changed:
                if state == .began || isAllowed { start(moved) }
                guard isFollowing else { return }
                watcher.moves(CGPoint(x: moved.x - slack.x, y: moved.y - slack.y))
            case .ended:
                if isAllowed { follow(.began, moved: moved, speed: speed) }
                end(moved, speed: speed)
            case .cancelled, .failed: end(moved, speed: nil)
            default: break
            }
        }

        private func start(_ moved: CGPoint) {
            guard !isFollowing else { return }
            isAllowed = false
            isFollowing = true
            // It took a few points to be sure: the screen doesn't jump by those.
            slack = CGPoint(x: min(max(moved.x, -Self.slack), Self.slack), y: min(max(moved.y, -Self.slack), Self.slack))
            watchTheFinger()
        }

        /// The end of a drag can stay out though the finger is gone: once the pages stood still where it had left
        /// them. Then it ends here, from where the finger was last.
        private func watchTheFinger() {
            watch?.cancel()
            watch = Task { [weak self] in
                while true {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled, let self, self.isFollowing else { return }
                    if self.isFingerDown() { continue }
                    #if DEBUG
                    NSLog("DRAG WITHOUT AN END: the finger is gone, the recognizer is in state %ld", self.pan.state.rawValue)
                    #endif
                    return self.end(self.pan.path.moved, speed: .zero)
                }
            }
        }

        private func end(_ moved: CGPoint, speed: CGPoint?) {
            isAllowed = false
            guard isFollowing else { return }
            isFollowing = false
            watch?.cancel()
            watcher.ends(moved, speed)
        }

        /// The finger's end may never come any more. Not at once: SwiftUI is in the middle of taking the view away.
        func lostTheScreen() {
            DispatchQueue.main.async { self.end(.zero, speed: nil) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touched = touch.view
            isAllowed = false
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            var way = pan.path.moved
            if way == .zero { way = pan.velocity(in: pan.view) }
            isAllowed = watcher.begins(PanStart(way: way, touched: touched, point: pan.path.down, window: pan.view?.window))
            return isAllowed
        }

        /// A list under the finger waits those few points until it's known whose drag this is.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}

/// A pan that also gets a drag it hears of too late. While the app is busy iOS keeps the finger's events, and
/// then can hand over the last one only: already lifted, far from where it came down. UIKit's own pan never saw
/// it move then, and gives up.
final class FingerPan: UIPanGestureRecognizer {
    private(set) var path = FingerPath()
    private weak var finger: UITouch?
    private let down = NSHashTable<UITouch>.weakObjects()

    /// Read from the touches themselves: iOS lets go of one that's over.
    var isFingerDown: Bool { down.allObjects.contains { $0.phase != .ended && $0.phase != .cancelled } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // No other finger is down: a new start, whatever was left.
        if event.allTouches.map({ $0.count <= touches.count }) ?? true {
            path.isOver()
            down.removeAllObjects()
        }
        for touch in touches {
            down.add(touch)
            if path.comesDown(at: touch.location(in: nil)) { finger = touch }
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        look(touches)
        super.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        look(touches)
        if state == .possible, let finger, touches.contains(finger), path.isDrag {
            state = .began   // asks its delegate, as ever
        }
        super.touchesEnded(touches, with: event)
    }

    override func reset() {
        super.reset()
        finger = nil
        down.removeAllObjects()
        path.isOver()
    }

    private func look(_ touches: Set<UITouch>) {
        guard let finger, touches.contains(finger) else { return }
        path.goes(to: finger.location(in: nil))
    }
}

/// Where a finger came down and how far it is from there. Kept after it's lifted, until the next one comes down.
struct FingerPath: Equatable {
    private(set) var down = CGPoint.zero
    private(set) var moved = CGPoint.zero
    private var fingers = 0
    /// As far as UIKit's pan waits before it's sure.
    private static let sure: CGFloat = 10

    /// True for the finger to follow: the first. Another one makes it a pinch, until all are lifted.
    mutating func comesDown(at point: CGPoint) -> Bool {
        fingers += 1
        guard fingers == 1 else { return false }
        down = point
        moved = .zero
        return true
    }

    mutating func goes(to point: CGPoint) { moved = CGPoint(x: point.x - down.x, y: point.y - down.y) }

    /// All fingers are lifted.
    mutating func isOver() { fingers = 0 }

    /// One finger, and far enough to mean it.
    var isDrag: Bool { fingers == 1 && hypot(moved.x, moved.y) > Self.sure }
}

/// A finger that just started to move, and what's under it.
@MainActor
struct PanStart {
    /// The first few points.
    var way: CGPoint
    var touched: UIView?
    /// Where the finger came down, in the window. Heard late, it's somewhere else by now.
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

    /// In something that scrolls.
    var isOnList: Bool { under.contains { $0 is UIScrollView } }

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
