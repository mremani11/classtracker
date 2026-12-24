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
/// selected one neutral (`raised` behind, `ink` icon), the others `inkFaint`. The caller places
/// it 24 pt from the bottom of the screen; see `MainTabView`.
struct FloatingTabBar: View {
    var items: [TabBarItem]
    @Binding var selection: Int
    /// While a swipe is under way: the tab that fills most of the screen. Nil: the selected one.
    var shown: Int?

    static let height: CGFloat = 60
    static let bottomGap: CGFloat = 24
    /// Room content keeps clear at the bottom so its last row isn't under the bar.
    static let contentClearance: CGFloat = height + bottomGap

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let selected = item.id == (shown ?? selection)
                Button {
                    Haptics.tap()
                    selection = item.id
                } label: {
                    TabBarIcon(item: item)
                        .foregroundStyle(selected ? Theme.ink : Theme.inkFaint)
                        .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46)
                        .background(selected ? Theme.raised : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                        .padding(.horizontal, 3)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("tab.\(item.label.lowercased())")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(.easeOut(duration: 0.15), value: shown ?? selection)
        .padding(.horizontal, 6)
        .frame(height: Self.height)
        .frame(maxWidth: CGFloat(items.count) * 72 + 12)
        .background(Theme.bar, in: Capsule())
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
    }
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
