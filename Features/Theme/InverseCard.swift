import SwiftUI
import UIKit

/// The cream cards that ask you something ("Was PHYS cancelled?", "BIO, Friday at 9:00"): `ink` behind,
/// `background` for the text. In light mode, where nothing was drawn, the same tokens turn it into a
/// dark card on cream.
enum InverseCard {
    static let fill = Theme.ink
    static let text = Theme.background
    /// Small text on the card.
    static let soft = dynamic(light: 0xD9CFC3, dark: 0x5E5046)
    /// The second button.
    static let button = dynamic(light: 0x4B382D, dark: 0xDCCFBE)
    /// A text button ("Change").
    static let link = dynamic(light: 0xF2A27A, dark: 0x8F3A1A)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

/// A 54 pt pill with a fill of its own, for buttons on coloured cards (`PickVote`, `PickOff`, `PickVouch`).
/// While it can't be used only its outline and its words are left, in `off`; in `whileSending` it keeps its look.
struct PillButtonStyle: ButtonStyle {
    var fill: Color
    var text: Color
    var border: Color = .clear
    var height: CGFloat = 54
    /// Its words while it can't be used: the small text of the card it's on.
    var off: Color = InverseCard.soft

    func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(configuration: configuration, look: self)
    }
}

private struct PillButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let look: PillButtonStyle
    @Environment(\.isEnabled) private var isEnabledNow
    @Environment(\.isSending) private var isSending

    private var isEnabled: Bool { isEnabledNow || isSending }

    /// One without a fill or an outline stays that way.
    private var isPlain: Bool { look.fill == .clear && look.border == .clear }

    var body: some View {
        configuration.label
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? look.text : look.off)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: look.height)
            .background(isEnabled ? look.fill : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(isEnabled ? look.border : isPlain ? .clear : look.off, lineWidth: 2))
            .contentShape(Capsule())
            .pressed(configuration.isPressed || isSending)
    }
}

private struct IsSendingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// What a button here started isn't done yet (`whileSending`).
    var isSending: Bool {
        get { self[IsSendingKey.self] }
        set { self[IsSendingKey.self] = newValue }
    }
}

extension View {
    /// Can't be tapped again until it's done. The pills keep their shape and dim as if pressed: they come back in a
    /// moment, unlike one that can't be used.
    func whileSending(_ isSending: Bool) -> some View {
        environment(\.isSending, isSending).disabled(isSending)
    }
}

/// A question card pointing up at the class it is about.
struct SpeechCard<Content: View>: View {
    var fill: Color
    /// Where the pointer is, 0…1 of the card's width. Nil: no pointer.
    var pointer: CGFloat?
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                GeometryReader { geo in
                    if let pointer {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(fill)
                            .frame(width: 20, height: 20)
                            .rotationEffect(.degrees(45))
                            .position(x: min(max(34, geo.size.width * pointer), geo.size.width - 34), y: 1)
                    }
                    RoundedRectangle(cornerRadius: 28, style: .continuous).fill(fill)
                }
            }
    }
}

/// Text broken into lines of about the same length (CSS `text-wrap: balance`), as the captions on
/// photos are drawn.
struct BalancedText: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        return text.sizeThatFits(ProposedViewSize(width: width(of: text, within: proposal.width), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }

    /// The narrowest width that needs no more lines than the full width does.
    private func width(of text: LayoutSubview, within limit: CGFloat?) -> CGFloat? {
        guard let limit, limit.isFinite, limit > 0 else { return nil }
        let height = text.sizeThatFits(ProposedViewSize(width: limit, height: nil)).height
        var low = limit * 0.3, high = limit
        for _ in 0..<8 {
            let middle = (low + high) / 2
            if text.sizeThatFits(ProposedViewSize(width: middle, height: nil)).height <= height + 0.5 {
                high = middle
            } else {
                low = middle
            }
        }
        return min(limit, high.rounded(.up))
    }
}

extension View {
    /// `animation`, or a plain fade when Reduce Motion is on.
    func calmAnimation<V: Equatable>(_ value: V, reduceMotion: Bool) -> some View {
        animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.3), value: value)
    }
}
