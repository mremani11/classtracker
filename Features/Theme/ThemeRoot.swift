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

    /// For every `.alert`: `.questions { $0.alert(…) }`. "Cancel" and "Stay" are ink; in `accentLine` they looked like
    /// the red of "Delete". An alert takes the tint of the view it hangs on (it ignores UIKit's `appearance`), so it
    /// hangs on an empty one behind this view, whose own tint stays.
    func questions<Asked: View>(@ViewBuilder _ ask: (Color) -> Asked) -> some View {
        background { ask(Color.clear).tint(Theme.ink) }
    }
}
