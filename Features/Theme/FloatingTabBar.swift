import SwiftUI

/// One tab in `FloatingTabBar`: an icon with no visible label. `label` is what VoiceOver reads.
struct TabBarItem: Identifiable, Hashable {
    var id: Int
    var label: String
    var systemImage: String
}

/// The floating pill tab bar (design README, Shape): 60 pt high on `bar`, icons only, the
/// selected one neutral (`raised` behind, `ink` icon), the others `inkFaint`. The caller places
/// it 24 pt from the bottom of the screen; see `MainTabView`.
struct FloatingTabBar: View {
    var items: [TabBarItem]
    @Binding var selection: Int

    static let height: CGFloat = 60
    static let bottomGap: CGFloat = 24
    /// Room content keeps clear at the bottom so its last row isn't under the bar.
    static let contentClearance: CGFloat = height + bottomGap

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let selected = item.id == selection
                Button {
                    selection = item.id
                } label: {
                    Image(systemName: item.systemImage)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(selected ? Theme.ink : Theme.inkFaint)
                        .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46)
                        .background(selected ? Theme.raised : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                        .padding(.horizontal, 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("tab.\(item.label.lowercased())")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .frame(height: Self.height)
        .frame(maxWidth: CGFloat(items.count) * 72 + 12)
        .background(Theme.bar, in: Capsule())
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
    }
}
