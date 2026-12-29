import SwiftUI
import UIKit

/// Colours of the printed and wooden things that look the same in light and dark: the bet's desk and
/// paper details, the yearbook page, and the recap over photos. Exact values from
/// `docs/design/source/PickBet.html`, `PickWeek.html` and `PickReel.html`.
enum Printed {
    static func hex(_ value: UInt32) -> Color { Color(uiColor: UIColor(hex: value)) }

    /// The dark tokens, whatever the phone's setting: text and pills on the desk, the reel and the
    /// winner card.
    static func dark(_ token: ThemeToken) -> Color { hex(token.hex.dark) }

    // The bet
    static let deskLine = hex(0x4D3326)
    static let deskChip = hex(0x402A1F)
    static let paperRule = hex(0xCDBFAE)
    static let signatureLine = hex(0xA8998A)
    static let mySignatureLine = hex(0xA5431F)
    static let signHere = hex(0x8F3A1A)
    static let signBox = hex(0xEBD9C3)
    static let caret = hex(0xC4552B)

    // The yearbook
    static let page = hex(0xEFE4D2)
    static let pageInk = hex(0x33241B)
    static let pageRule = hex(0xCBB99F)
    static let polaroid = hex(0xFFFDF8)
    static let ribbon = hex(0x6E2F24)
    static let onRibbon = hex(0xF3E3C4)
    /// The cover's frame and the edges of its pictures (`PickBook.html`; the cover itself is `ribbon`).
    static let foil = hex(0xD9B46A)
    /// The dashed place of a class I missed.
    static let missedLine = hex(0xA08D79)
    /// Classes I went to without taking a photo, one colour per course.
    static let courses = [hex(0x5B6B74), hex(0xC09A80), hex(0x9DA683), hex(0x687155), hex(0x8A6450), hex(0x4B5268),
                          hex(0x8FA0A8), hex(0x7A5D49)]

    /// Behind the winner when they posted no photo (`PickReel.html`).
    static let winnerSky = hex(0x3D6B8A)
}

/// A wide pill button, 54 pt high, in any colours: the buttons of the bet, the recap, the yearbook page
/// and the new-badge moment (`PrimaryButtonStyle` is the 52 pt apricot one). Grows with the text size.
struct WidePillStyle: ButtonStyle {
    var fill: Color
    var text: Color
    var outline: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        WidePillBody(configuration: configuration, fill: fill, text: text, outline: outline)
    }

    /// Apricot with brick text: the one thing to do.
    static var main: WidePillStyle { WidePillStyle(fill: Theme.accent, text: Theme.onAccent) }
    /// Off-white with brick text: done, or a plain choice over a photo or the desk.
    static var light: WidePillStyle { WidePillStyle(fill: Printed.dark(.ink), text: Theme.onAccent) }
    /// Dark on the bet's desk.
    static var desk: WidePillStyle { WidePillStyle(fill: Printed.deskChip, text: Printed.dark(.ink)) }
}

private struct WidePillBody: View {
    let configuration: ButtonStyleConfiguration
    let fill: Color
    let text: Color
    let outline: Color?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isSending) private var isSending

    var body: some View {
        configuration.label
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .multilineTextAlignment(.center)
            .foregroundStyle(looksOn ? text : OffButton.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(looksOn ? fill : OffButton.fill, in: Capsule())
            .overlay {
                if let outline, looksOn { Capsule().strokeBorder(outline, lineWidth: 2) }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed || isSending ? 0.8 : 1)
    }

    private var looksOn: Bool { isEnabled || isSending }
}

/// The mockups' plain back arrow or ✕: 22 pt, round lines, a 44 pt target. For screens that hide the
/// navigation bar.
struct PlainIconButton: View {
    enum Icon { case back, close }

    var icon: Icon
    var label: String
    var color: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            PlainIconShape(icon: icon)
                .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                .frame(width: 22, height: 22)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
    }
}

private struct PlainIconShape: Shape {
    var icon: PlainIconButton.Icon

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        switch icon {
        case .back:
            path.addLines([p(15, 5), p(8, 12), p(15, 19)])
        case .close:
            path.addLines([p(6, 6), p(18, 18)])
            path.addLines([p(18, 6), p(6, 18)])
        }
        return path
    }
}

extension View {
    /// Screens that hide the navigation bar lose the swipe back from the left edge: this brings it back.
    func edgeSwipeBack(_ action: @escaping () -> Void) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: 25, coordinateSpace: .global).onEnded { drag in
                if drag.startLocation.x < 24, drag.translation.width > 80, abs(drag.translation.height) < 80 { action() }
            })
    }
}
