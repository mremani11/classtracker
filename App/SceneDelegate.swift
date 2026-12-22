import SwiftUI
import UIKit
import Observation

/// Owns the window, so its root view controller can say how the clock is drawn: white over a dark photo,
/// also in light mode. SwiftUI has no switch for that on a screen without a navigation bar.
@MainActor
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let phase = AppPhase()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = ClockHostingController(rootView: AppRoot(phase: phase))
        window.makeKeyAndVisible()
        self.window = window
    }

    func sceneDidBecomeActive(_ scene: UIScene) { phase.value = .active }
    func sceneWillResignActive(_ scene: UIScene) { phase.value = .inactive }
    func sceneWillEnterForeground(_ scene: UIScene) { phase.value = .inactive }
    func sceneDidEnterBackground(_ scene: UIScene) { phase.value = .background }
}

/// What SwiftUI's own app shell keeps in `\.scenePhase`; here the scene delegate does.
@MainActor
@Observable
final class AppPhase {
    var value: ScenePhase = .inactive
}

struct AppRoot: View {
    var phase: AppPhase

    var body: some View {
        RootView()
            .cameraRouting()   // class-start reminder tap → camera for that class, full screen
            .tendanceTheme()
            .environment(\.scenePhase, phase.value)
    }
}
