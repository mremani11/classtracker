import SwiftUI

/// Keeps what scrolls out from under the clock, on screens without a navigation bar.
extension View {
    /// `color`: the screen's own background.
    func coveredStatusBar(_ color: Color = Theme.background) -> some View {
        overlay(alignment: .top) { StatusBarStrip(color: color) }
    }

    /// For a screen with a picture behind its text, which no strip would match: the text itself ends below
    /// the clock.
    func clippedBelowStatusBar() -> some View {
        mask { Rectangle().ignoresSafeArea(edges: [.horizontal, .bottom]) }
    }
}

private struct StatusBarStrip: View {
    var color: Color

    var body: some View {
        Color.clear
            .frame(height: 0)
            .background(color, ignoresSafeAreaEdges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
