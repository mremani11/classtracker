import UIKit

/// Closes everything that's open over the app: Stories, the recap, any sheet, alert or share sheet,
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

    private static var roots: [UIViewController] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap(\.rootViewController)
    }
}
