import SwiftUI
import UIKit

extension EnvironmentValues {
    /// Room the floating tab bar (and the Snap button) takes at the bottom, above the home indicator's
    /// area. Set by `MainTabView`.
    var tabBarClearance: CGFloat {
        get { self[TabBarClearanceKey.self] }
        set { self[TabBarClearanceKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// Which tab this is in; nil outside the tabs.
    var tabPage: TabRouter.Tab? {
        get { self[TabPageKey.self] }
        set { self[TabPageKey.self] = newValue }
    }
}

private struct TabPageKey: EnvironmentKey {
    static let defaultValue: TabRouter.Tab? = nil
}

private struct TabBarClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension View {
    /// Put this on the root view **inside** a tab's `NavigationStack`: the last row of that screen, and of
    /// every screen pushed on it, can then scroll clear of the floating tab bar.
    ///
    /// A `safeAreaInset` around the stack doesn't do it: the stack is a UIKit navigation controller, and
    /// the lists inside it only see that controller's safe area. So this adds the room there.
    func clearsTabBar() -> some View { modifier(ClearsTabBar()) }
}

private struct ClearsTabBar: ViewModifier {
    @Environment(\.tabBarClearance) private var clearance
    @Environment(\.tabPage) private var tab

    func body(content: Content) -> some View {
        content.background(NavigationInset(bottom: clearance, tab: tab).accessibilityHidden(true))
    }
}

private struct NavigationInset: UIViewControllerRepresentable {
    var bottom: CGFloat
    var tab: TabRouter.Tab?

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.bottom = bottom
        controller.appTab = tab
        controller.apply()
    }

    final class Controller: UIViewController {
        var bottom: CGFloat = 0
        /// Not `tab`: that's UIKit's own since iOS 18.
        var appTab: TabRouter.Tab?

        /// Nothing until this is inside the navigation controller, so every moment that can happen asks.
        func apply() {
            if let appTab, let navigationController { Swiping.shared.watch(navigationController, on: appTab) }
            guard let navigation = navigationController, navigation.additionalSafeAreaInsets.bottom != bottom else { return }
            navigation.additionalSafeAreaInsets.bottom = bottom
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            apply()
        }
    }
}
