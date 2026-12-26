import SwiftUI

/// The Crew on the Board, and while it changes the one it changes to. The page stays where it is: every part of
/// it that differs goes over from one to the other (`PassingOver`), as far as the finger is (`Swiping.crewPart`).
struct CrewPair {
    var from: CrewLook
    var to: CrewLook?

    /// The same for something that not every Crew has, like a sixth row: the Crews that have it, and whether it
    /// stays, goes or comes. Nil: neither has it.
    func having(_ has: (CrewLook) -> Bool) -> (pair: CrewPair, side: CrewSide)? {
        guard let to else { return has(from) ? (self, .both) : nil }
        switch (has(from), has(to)) {
        case (true, true): return (self, .both)
        case (true, false): return (CrewPair(from: from), .leaving)
        case (false, true): return (CrewPair(from: to), .coming)
        case (false, false): return nil
        }
    }
}

/// Which Crew a part of the Board belongs to while it changes.
enum CrewSide {
    /// Both, or there is only one: it stays.
    case both
    case leaving, coming

    /// How much of it is there, 0…1.
    func share(_ part: CGFloat) -> CGFloat {
        switch self {
        case .both: return 1
        case .leaving: return min(1, max(0, 1 - part))
        case .coming: return min(1, max(0, part))
        }
    }
}

/// How a part of the Board gives way to the other Crew's. Nothing goes sideways: that is for pages.
enum PassingStyle {
    /// Words and numbers: the old ones leave upwards, the new ones come from below.
    case words
    /// A picture: the new one appears on top of the old one.
    case picture
    /// A card or an outline: it only fades.
    case plain

    /// How visible it is with `share` of it there. Words are nearly gone before the others come: two texts
    /// through each other can't be read.
    func opacity(_ share: CGFloat, side: CrewSide) -> Double {
        switch self {
        case .words: return Double(min(1, max(0, (share - 0.4) / 0.6)))
        case .picture: return side == .leaving ? 1 : Double(share)
        case .plain: return Double(share)
        }
    }

    /// How far it is from its place, in points down.
    func lift(_ share: CGFloat, side: CrewSide) -> CGFloat {
        guard self == .words else { return 0 }
        return (side == .coming ? 1 : -1) * 12 * (1 - share)
    }
}

/// One value of each Crew's in the same place. What is the same in both doesn't move at all.
struct PassingOver<Value: Equatable, Content: View>: View {
    var pair: CrewPair
    var alignment: Alignment = .center
    var style: PassingStyle = .words
    var value: (CrewLook) -> Value
    @ViewBuilder var content: (Value) -> Content

    private struct Item: Identifiable {
        var id: String
        var value: Value
        var side: CrewSide
    }

    /// By Crew, so that the new one is still the same view once the old one is gone.
    private var items: [Item] {
        let old = value(pair.from)
        guard let to = pair.to else { return [Item(id: pair.from.id, value: old, side: .both)] }
        let new = value(to)
        return old == new ? [Item(id: pair.from.id, value: old, side: .both)]
            : [Item(id: pair.from.id, value: old, side: .leaving), Item(id: to.id, value: new, side: .coming)]
    }

    var body: some View {
        CrewBlend(alignment: alignment) {
            ForEach(items) { item in
                content(item.value).passes(item.side, style).transition(.identity)
            }
        }
    }
}

/// Room for one Crew's part and the other's in the same place: as high and as wide as the way between them.
struct CrewBlend<Content: View>: View {
    var alignment: Alignment = .center
    @ViewBuilder var content: Content

    var body: some View {
        // Read here, so that a moving finger only lays this out again.
        BlendLayout(part: Swiping.shared.crewPart, alignment: alignment) { content }
    }
}

extension View {
    /// Directly inside a `CrewBlend`.
    func passes(_ side: CrewSide, _ style: PassingStyle) -> some View {
        modifier(Passes(side: side, style: style)).layoutValue(key: CrewSideKey.self, value: side)
    }
}

struct CrewSideKey: LayoutValueKey {
    static let defaultValue = CrewSide.both
}

private struct Passes: ViewModifier {
    var side: CrewSide
    var style: PassingStyle

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .modifier(PassingEffect(share: side.share(Swiping.shared.crewPart), side: side, style: style, lifts: !reduceMotion))
            .accessibilityHidden(side == .coming)
    }
}

private struct PassingEffect: ViewModifier, Animatable {
    var share: CGFloat
    var side: CrewSide
    var style: PassingStyle
    var lifts: Bool

    var animatableData: CGFloat {
        get { share }
        set { share = newValue }
    }

    func body(content: Content) -> some View {
        let there = min(1, max(0, share))
        content
            .opacity(style.opacity(there, side: side))
            .offset(y: lifts ? style.lift(there, side: side) : 0)
    }
}

struct BlendLayout: Layout {
    var part: CGFloat
    var alignment: Alignment

    var animatableData: CGFloat {
        get { part }
        set { part = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        Self.blend(subviews.map { ($0.sizeThatFits(proposal), $0[CrewSideKey.self].share(part)) })
    }

    /// Something only one Crew has takes less and less room downwards, but stays as wide as it is.
    static func blend(_ parts: [(size: CGSize, share: CGFloat)]) -> CGSize {
        guard let widest = parts.map(\.size.width).max() else { return .zero }
        let all = parts.reduce(0) { $0 + $1.share }
        let height = parts.reduce(CGFloat(0)) { $1.share > 0 ? $0 + $1.size.height * $1.share : $0 }
        guard all > 0, widest.isFinite else { return CGSize(width: widest, height: height) }
        return CGSize(width: parts.reduce(0) { $0 + $1.size.width * $1.share } / all, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let x: CGFloat = alignment.horizontal == .leading ? 0 : (alignment.horizontal == .trailing ? 1 : 0.5)
        let y: CGFloat = alignment.vertical == .top ? 0 : (alignment.vertical == .bottom ? 1 : 0.5)
        for view in subviews {
            let size = view.sizeThatFits(proposal)
            view.place(at: CGPoint(x: bounds.minX + (bounds.width - size.width) * x, y: bounds.minY + (bounds.height - size.height) * y),
                       proposal: proposal)
        }
    }
}
