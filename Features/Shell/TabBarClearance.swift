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

    func body(content: Content) -> some View {
        content.background(NavigationInset(bottom: clearance).accessibilityHidden(true))
    }
}

private struct NavigationInset: UIViewControllerRepresentable {
    var bottom: CGFloat

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.bottom = bottom
        controller.apply()
    }

    final class Controller: UIViewController {
        var bottom: CGFloat = 0

        /// Nothing until this is inside the navigation controller, so every moment that can happen asks.
        func apply() {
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
