import SwiftUI
import ClassDomain

/// The row of my badges on Me: my four latest kinds, newest first. Tapping it opens the shelf
/// (`BadgeShelfView`).
struct BadgeShelfEntry: View {
    /// Mine, newest first (`HomeStats.badges`).
    var badges: [ClassDomain.Badge]
    var open: () -> Void

    var body: some View {
        let kinds = Array(badges.map(\.kind).uniqued().prefix(4))
        Button(action: open) {
            Group {
                if kinds.isEmpty {
                    Text("No badges yet. Go to every class for a week to earn your first.")
                        .font(.figtree(.footnote))
                        .foregroundStyle(Theme.inkMute)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 4)
                } else {
                    BadgeRow(kinds: kinds)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityHint("Opens all your badges")
        .accessibilityIdentifier("me.badges")
    }
}

/// Up to four badges side by side, as drawn on Me and on a friend's page.
struct BadgeRow: View {
    var kinds: [BadgeKind]

    private static let tilts: [Double] = [-5, 4, -3, 5]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(Array(kinds.enumerated()), id: \.element) { i, kind in
                VStack(spacing: 8) {
                    BadgeTile(kind: kind, tilt: Self.tilts[i % Self.tilts.count])
                    Text(BadgeCopy.title(kind))
                        .font(.figtree(.caption))
                        .tracking(-0.13)
                        .foregroundStyle(Theme.inkSoft)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: 86)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Badge: \(BadgeCopy.title(kind)). \(BadgeCopy.blurb(kind))")
            }
        }
        // No spacer: its gap would make the row, and with it the whole page, wider than the screen allows.
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
