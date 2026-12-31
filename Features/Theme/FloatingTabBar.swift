import SwiftUI
import UIKit

/// One tab in `FloatingTabBar`: an icon with its word below, which VoiceOver reads too.
struct TabBarItem: Identifiable, Hashable {
    var id: Int
    var label: String
    var systemImage: String
    /// The designed icon; nil = the SF Symbol.
    var icon: SVGIconData? = nil
}

/// Which designed icon a tab shows (hashable, unlike a `Shape`).
enum SVGIconData: Hashable {
    case home, board, me

    var shape: SVGIcon {
        switch self {
        case .home: return .home
        case .board: return .board
        case .me: return .me
        }
    }
}

/// The floating pill tab bar (design README, Shape): 66 pt high on `bar`, each tab an icon with its word below, the
/// selected one neutral (`raised` behind, `ink`), the others `inkMute`. The highlight is one shape that glides from
/// tab to tab. With larger text the bar grows, up to twice the size of the words. The caller places it 24 pt from
/// the bottom of the screen; see `MainTabView`.
struct FloatingTabBar: View {
    var items: [TabBarItem]
    @Binding var selection: Int
    /// Where the highlight is, in tabs from the left: between two while the pages move. Nil: on the selected one.
    var position: CGFloat?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    static let bottomGap: CGFloat = 24
    /// The words stop growing here, at about twice their size: three of them have to fit a small iPhone.
    static let largestText = DynamicTypeSize.accessibility2
    fileprivate static let wordSize: CGFloat = 13
    private static let inside: CGFloat = 6, between: CGFloat = 4

    /// 66 pt as drawn, and more when the words are larger.
    static func height(_ textSize: DynamicTypeSize = .large) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(textSize, largestText)))
        let word = UIFontMetrics(forTextStyle: .footnote).scaledValue(for: wordSize, compatibleWith: traits)
        return (66 + max(0, word - wordSize) * 1.25).rounded(.up)
    }

    /// Room content keeps clear at the bottom so its last row isn't under the bar.
    static func contentClearance(_ textSize: DynamicTypeSize = .large) -> CGFloat { height(textSize) + bottomGap }

    /// How much the tab at `index` is the selected one, 0…1, with the highlight at `position`.
    static func share(of index: Int, at position: CGFloat) -> CGFloat { max(0, 1 - abs(position - CGFloat(index))) }

    var body: some View {
        let last = CGFloat(max(0, items.count - 1))
        let position = min(last, max(0, self.position ?? CGFloat(items.firstIndex { $0.id == selection } ?? 0)))
        Group {
            if reduceMotion {
                tabs(at: position)   // the colours fade, nothing slides
            } else {
                Gliding(position: position) { tabs(at: $0) }
            }
        }
        .animation(Picked.glide(reduceMotion: reduceMotion), value: selection)
        .padding(Self.inside)
        .frame(height: Self.height(textSize))
        .background(Theme.bar, in: Capsule())
        .padding(.horizontal, 16)
        .dynamicTypeSize(...Self.largestText)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
    }

    private func tabs(at position: CGFloat) -> some View {
        // The one that fills most of the screen.
        let shown = Int((self.position ?? position).rounded())
        return HStack(spacing: Self.between) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let share = Self.share(of: index, at: position)
                Button {
                    Haptics.tap()
                    selection = item.id
                } label: {
                    TabBarIcon(item: item)
                        .foregroundStyle(Theme.inkMute)
                        .overlay { TabBarIcon(item: item).foregroundStyle(Theme.ink).opacity(share) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { if reduceMotion { Capsule().fill(Theme.raised).opacity(share) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityShowsLargeContentViewer {
                    Label { Text(item.label) } icon: { Image(systemName: item.systemImage) }
                }
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("tab.\(item.label.lowercased())")
                .accessibilityAddTraits(index == shown ? .isSelected : [])
            }
        }
        .background {
            if !reduceMotion {
                GeometryReader { geo in
                    let count = CGFloat(max(1, items.count))
                    let width = max(0, (geo.size.width - Self.between * (count - 1)) / count)
                    Capsule().fill(Theme.raised)
                        .frame(width: width, height: geo.size.height)
                        .position(x: position * (width + Self.between) + width / 2, y: geo.size.height / 2)
                }
            }
        }
    }
}

/// Draws its content for every step of the way, so that a tab the highlight only passes lights up too.
private struct Gliding<Content: View>: View, Animatable {
    var position: CGFloat
    @ViewBuilder var content: (CGFloat) -> Content

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View { content(position) }
}

private struct TabBarIcon: View {
    var item: TabBarItem

    var body: some View {
        VStack(spacing: 1) {
            if let icon = item.icon {
                icon.shape.stroked(size: 23)
            } else {
                Image(systemName: item.systemImage).font(.system(size: 21, weight: .medium))
            }
            Text(item.label)
                .font(.figtree(size: FloatingTabBar.wordSize, .semibold, relativeTo: .footnote))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}
