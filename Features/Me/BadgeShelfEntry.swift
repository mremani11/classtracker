import SwiftUI
import ClassDomain

/// The row of my badges on Me: my four latest kinds, newest first, each with how often. Tapping it opens the shelf
/// (`BadgeShelfView`).
struct BadgeShelfEntry: View {
    /// Mine, newest first (`HomeStats.badges`).
    var badges: [ClassDomain.Badge]
    var open: () -> Void

    var body: some View {
        let latest = Array(Badges.tallies(badges).prefix(4))
        Button(action: open) {
            Group {
                if latest.isEmpty {
                    Text("No badges yet. Go to every class for a week to earn your first.")
                        .font(.figtree(.footnote))
                        .foregroundStyle(Theme.inkMute)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 4)
                } else {
                    BadgeRow(badges: latest)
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
    var badges: [BadgeTally]

    private static let tilts: [Double] = [-5, 4, -3, 5]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(Array(badges.enumerated()), id: \.element.kind) { i, badge in
                VStack(spacing: 8) {
                    BadgeTile(kind: badge.kind, times: badge.times, tilt: Self.tilts[i % Self.tilts.count])
                    Text(BadgeWords.title(badge.kind))
                        .font(.figtree(.caption))
                        .tracking(-0.13)
                        .foregroundStyle(Theme.inkSoft)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: 86)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Badge: \(BadgeWords.spoken(badge.kind, times: badge.times)). \(BadgeCopy.blurb(badge.kind))")
            }
        }
        // No spacer: its gap would make the row, and with it the whole page, wider than the screen allows.
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
