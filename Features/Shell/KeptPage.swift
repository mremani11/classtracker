import SwiftUI
import UIKit

/// One tab, in a UIKit container of its own. While it isn't on screen its view is **taken out** of the
/// window: nothing of it is drawn, ticks, or can be read by VoiceOver, Switch Control or Voice Control. Its
/// controller is kept, and with it everything the tab remembers: what's open, typed and scrolled.
///
/// Hiding it isn't enough. What a `NavigationStack` shows is a UIKit view that SwiftUI hands to assistive
/// technology itself, whatever its `isHidden`, or the `opacity` and `accessibilityHidden` around it, say.
struct KeptPage<Content: View>: UIViewControllerRepresentable {
    var isOnScreen: Bool
    @ViewBuilder var content: Content

    func makeUIViewController(context: Context) -> KeptPageController {
        KeptPageController(root(context))
    }

    func updateUIViewController(_ controller: KeptPageController, context: Context) {
        controller.page.rootView = root(context)
        controller.putOnScreen(isOnScreen)
        if !isOnScreen { controller.buildSoon() }
    }

    /// A hosting controller starts from an empty environment: this one goes on with the app's.
    private func root(_ context: Context) -> AnyView { AnyView(content.environment(\.self, context.environment)) }
}

final class KeptPageController: UIViewController {
    let page: UIHostingController<AnyView>
    private var isBuilt = false

    init(_ root: AnyView) {
        page = UIHostingController(rootView: root)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        page.view.backgroundColor = .clear
        page.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    /// Lays the page out once while it waits, still outside the window, so that the first swipe to it doesn't
    /// have to: that would hold up the finger. It hasn't appeared, so nothing in it starts.
    func buildSoon() {
        guard !isBuilt else { return }
        isBuilt = true
        // Not in the middle of SwiftUI's own update.
        DispatchQueue.main.async { [self] in
            guard page.parent == nil else { return }
            page.view.frame = view.bounds
            page.view.layoutIfNeeded()
        }
    }

    func putOnScreen(_ isOnScreen: Bool) {
        loadViewIfNeeded()
        guard isOnScreen != (page.parent != nil) else { return }
        if isOnScreen {
            isBuilt = true
            addChild(page)
            page.view.frame = view.bounds
            view.addSubview(page.view)
            page.didMove(toParent: self)
        } else {
            page.willMove(toParent: nil)
            page.view.removeFromSuperview()
            page.removeFromParent()
        }
    }
}

extension View {
    /// Once, when this screen is opened. `onAppear` also runs each time its tab comes back into the window, or a
    /// cover over it goes: wrong for anything that changes something.
    func onOpening(_ action: @escaping () -> Void) -> some View { modifier(OnOpening(action: action)) }
}

private struct OnOpening: ViewModifier {
    var action: () -> Void
    @State private var isDone = false

    func body(content: Content) -> some View {
        content.onAppear {
            guard !isDone else { return }
            isDone = true
            action()
        }
    }
}
