import SwiftUI

/// Keeps what scrolls out from under the clock, on screens without a navigation bar.
extension View {
    /// `color`: the screen's own background.
    func coveredStatusBar(_ color: Color = Theme.background) -> some View {
        overlay(alignment: .top) { StatusBarStrip(color: color) }
    }

    /// The same for a page that starts with a photo up to the top edge (Home, the Board): nothing until it
    /// scrolls. Put `tellsStatusBar` on the photo.
    func coveredStatusBar(over top: PhotoUnderStatusBar) -> some View {
        overlay(alignment: .top) {
            StatusBarStrip(color: top == .gone ? Theme.background : PhotoUnderStatusBar.color)
                .opacity(top == .atRest ? 0 : 1)
                .animation(.easeOut(duration: 0.15), value: top)
        }
    }

    /// On the photo at the top of a scrolling page: how much of it is still under the clock.
    func tellsStatusBar(_ top: Binding<PhotoUnderStatusBar>) -> some View {
        background {
            GeometryReader { geo in
                let now = PhotoUnderStatusBar(photo: geo.frame(in: .global))
                Color.clear.onChange(of: now, initial: true) { _, new in top.wrappedValue = new }
            }
        }
    }

    /// For a screen with a picture behind its text, which no strip would match: the text itself ends below
    /// the clock.
    func clippedBelowStatusBar() -> some View {
        mask { Rectangle().ignoresSafeArea(edges: [.horizontal, .bottom]) }
    }
}

/// Where the photo at the top of a page is.
enum PhotoUnderStatusBar: Equatable {
    /// Up to the top edge, with its own dark film behind the clock.
    case atRest
    /// Scrolled a bit: the names and words on it would run through the clock.
    case scrolled
    /// Only the page is left there.
    case gone

    /// - Parameter photo: its frame on the screen.
    init(photo: CGRect) {
        if photo.minY > -10 { self = .atRest } else { self = photo.maxY > 60 ? .scrolled : .gone }
    }

    /// The film on the photo.
    static let color = Printed.hex(0x120D0A)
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
