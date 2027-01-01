import UIKit
import ClassDomain

/// Closes everything that's open over the app: the recap, any sheet, alert or share sheet,
/// however deep. SwiftUI can't present from the root while something else is up, and the camera has to
/// come first: the photo is how a class counts.
@MainActor
enum ScreenCloser {
    /// Returns when nothing is open any more (at once if nothing was). The views' own "is open" state
    /// follows: SwiftUI resets it when its screen is gone.
    static func closeAll() async {
        var closed = false
        for _ in 0..<80 {
            let open = roots.filter { $0.presentedViewController != nil }
            if open.isEmpty { break }
            closed = true
            for root in open {
                // UIKit ignores this while something is still coming up or going away: asked again below.
                guard let top = root.presentedViewController, !top.isBeingPresented, !top.isBeingDismissed else { continue }
                root.dismiss(animated: false)
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        if closed { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// Something covers the pages: the camera, a photo, a sheet, a question. Stories count apart (`ScreenTurn`).
    static var isAnythingOpen: Bool { roots.contains { $0.presentedViewController != nil } }

    private static var roots: [UIViewController] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap(\.rootViewController)
    }
}

extension ScreenTurn {
    /// What's on screen now, or about to be.
    @MainActor static var current: ScreenTurn {
        let camera = PhotoRouter.shared
        return ScreenTurn(recap: RecapCenter.shared.turn.holdsTheScreen(at: .now), camera: camera.isOpening || camera.cameraRequest != nil,
                          stories: TabRouter.shared.stories != nil, other: ScreenCloser.isAnythingOpen,
                          question: AlertsQuestion.shared.turn.holdsTheScreen)
    }
}
