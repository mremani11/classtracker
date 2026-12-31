import SwiftUI
import ClassDomain

/// Up to four badges side by side, on a friend's page; two by two with very large text.
struct BadgeRow: View {
    var badges: [BadgeTally]

    @Environment(\.dynamicTypeSize) private var typeSize

    private static let tilts: [Double] = [-5, 4, -3, 5]

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 2), spacing: 22) {
                    tiles(lines: 3)
                }
                // Bigger than this "Comeback" doesn't fit in half the screen and would be cut in two.
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            } else {
                HStack(alignment: .top, spacing: 8) { tiles(lines: 2, width: 86) }
            }
        }
        // No spacer: its gap would make the row, and with it the whole page, wider than the screen allows.
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tiles(lines: Int, width: CGFloat? = nil) -> some View {
        ForEach(Array(badges.enumerated()), id: \.element.kind) { i, badge in
            VStack(spacing: 8) {
                BadgeTile(kind: badge.kind, times: badge.times, tilt: Self.tilts[i % Self.tilts.count])
                Text(BadgeWords.title(badge.kind))
                    .font(.figtree(.caption))
                    .tracking(-0.13)
                    .foregroundStyle(Theme.inkSoft)
                    .multilineTextAlignment(.center)
                    .lineLimit(lines)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: width ?? .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Badge: \(BadgeWords.spoken(badge.kind, times: badge.times)). \(BadgeCopy.blurb(badge.kind))")
        }
    }
}
