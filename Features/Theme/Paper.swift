import SwiftUI

/// The bet's sheet of paper (`docs/design/source/PickBet.html`): `Theme.Bet.paper`, printed
/// text in `paperInk`, a slight tilt, 3 pt corners and the only kind of drop shadow the design
/// allows (paper things). Lay it on `Theme.Bet.desk`. Same in light and dark.
///
///     Paper { Text("Whoever goes least buys coffee").font(.handwriting(size: 54)) }
struct Paper<Content: View>: View {
    /// Degrees; the mockup tilts the sheet −1.6°.
    var tilt: Double = -1.6
    @ViewBuilder var content: Content

    var body: some View {
        content
            .foregroundStyle(Theme.Bet.paperInk)
            .padding(.vertical, 30)
            .padding(.horizontal, 26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // The shadow belongs to the sheet only: on the whole view, the writing would cast one too.
                RoundedRectangle(cornerRadius: 3).fill(Theme.Bet.paper)
                    .shadow(color: .black.opacity(0.35), radius: 15, x: 0, y: 16)
            }
            .rotationEffect(.degrees(tilt))
            .environment(\.colorScheme, .light)
    }
}

/// Handwriting in the bet's pen ink (Reenie Beanie).
struct Handwriting: View {
    var text: String
    var size: CGFloat = 54

    var body: some View {
        Text(text)
            .font(.handwriting(size: size))
            .foregroundStyle(Theme.Bet.pen)
            .unclippedHandwriting()
    }
}

extension View {
    /// Reenie Beanie's tall letters lean out of their box and get cut off at the start of a line: draws
    /// the text with some room around it. The layout doesn't change.
    func unclippedHandwriting(_ room: CGFloat = 10) -> some View {
        padding(room).drawingGroup().padding(-room)
    }
}
