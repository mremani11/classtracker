import SwiftUI

/// One tab in `FloatingTabBar`: an icon with no visible label. `label` is what VoiceOver reads.
struct TabBarItem: Identifiable, Hashable {
    var id: Int
    var label: String
    var systemImage: String
    /// The designed icon; nil = the SF Symbol.
    var icon: SVGIconData? = nil
}

/// Which designed icon a tab shows (hashable, unlike a `Shape`).
enum SVGIconData: Hashable {
    case home, stories, board, me

    var shape: SVGIcon {
        switch self {
        case .home: return .home
        case .stories: return .stories
        case .board: return .board
        case .me: return .me
        }
    }
}

/// The floating pill tab bar (design README, Shape): 60 pt high on `bar`, icons only, the
/// selected one neutral (`raised` behind, `ink` icon), the others `inkFaint`. The highlight is one shape that
/// glides from icon to icon. The caller places the bar 24 pt from the bottom of the screen; see `MainTabView`.
struct FloatingTabBar: View {
    var items: [TabBarItem]
    @Binding var selection: Int
    /// Where the highlight is, in icons from the left: between two while the pages move. Nil: on the selected one.
    var position: CGFloat?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 60
    static let bottomGap: CGFloat = 24
    /// Room content keeps clear at the bottom so its last row isn't under the bar.
    static let contentClearance: CGFloat = height + bottomGap

    /// How much the icon at `index` is the selected one, 0…1, with the highlight at `position`.
    static func share(of index: Int, at position: CGFloat) -> CGFloat { max(0, 1 - abs(position - CGFloat(index))) }

    var body: some View {
        let last = CGFloat(max(0, items.count - 1))
        let position = min(last, max(0, self.position ?? CGFloat(items.firstIndex { $0.id == selection } ?? 0)))
        Group {
            if reduceMotion {
                icons(at: position)   // the colours fade, nothing slides
            } else {
                Gliding(position: position) { icons(at: $0) }
            }
        }
        .animation(Picked.glide(reduceMotion: reduceMotion), value: selection)
        .padding(.horizontal, 6)
        .frame(height: Self.height)
        .frame(maxWidth: CGFloat(items.count) * 72 + 12)
        .background(Theme.bar, in: Capsule())
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
    }

    private func icons(at position: CGFloat) -> some View {
        // The one that fills most of the screen.
        let shown = Int((self.position ?? position).rounded())
        return HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let share = Self.share(of: index, at: position)
                Button {
                    Haptics.tap()
                    selection = item.id
                } label: {
                    TabBarIcon(item: item)
                        .foregroundStyle(Theme.inkFaint)
                        .overlay { TabBarIcon(item: item).foregroundStyle(Theme.ink).opacity(share) }
                        .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46)
                        .background { if reduceMotion { Capsule().fill(Theme.raised).opacity(share) } }
                        .contentShape(Capsule())
                        .padding(.horizontal, 3)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("tab.\(item.label.lowercased())")
                .accessibilityAddTraits(index == shown ? .isSelected : [])
            }
        }
        .background {
            if !reduceMotion {
                GeometryReader { geo in
                    let width = geo.size.width / CGFloat(max(1, items.count))
                    Capsule().fill(Theme.raised)
                        .frame(width: max(0, width - 6), height: 46)
                        .position(x: (position + 0.5) * width, y: geo.size.height / 2)
                }
            }
        }
    }
}

/// Draws its content for every step of the way, so that an icon the highlight only passes lights up too.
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
        if let icon = item.icon {
            icon.shape.stroked(size: 24, lineWidth: 2, round: false)
        } else {
            Image(systemName: item.systemImage).font(.system(size: 22, weight: .medium))
        }
    }
}
