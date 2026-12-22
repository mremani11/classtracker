import SwiftUI

extension View {
    /// Applied once at the root (`ClassTrackerApp`): Figtree body text in `ink` everywhere a
    /// screen doesn't say otherwise, and `accentLine` for controls (links, toggles, back buttons).
    /// Navigation titles are set in UIKit by `ThemeAppearance`.
    func tendanceTheme() -> some View {
        font(.figtree(.body))
            .foregroundStyle(Theme.ink)
            .tint(Theme.accentLine)
    }
}
