import SwiftUI
import UIKit
import ClassDomain

/// Small pieces every social screen shares: avatars, the circle palette, haptics, the
/// opt-out badge and inline error text.

enum CirclePalette {
    static let colors: [Color] = [.orange, .pink, .teal, .indigo, .green, .purple, .blue, .mint, .red, .cyan]

    /// The same colour for a member on every screen and every phone.
    static func color(for memberID: String) -> Color { StableHash.pick(colors, for: memberID) }
}

struct MemberAvatar: View {
    var memberID: String
    var name: String
    var size: CGFloat = 36

    var body: some View {
        let color = CirclePalette.color(for: memberID)
        Circle()
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.45, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

/// Shown next to a member who opted out of missed-class posts (on the leaderboard and profile).
struct OptedOutBadge: View {
    var compact = false

    var body: some View {
        Label(compact ? "hides misses" : "Hides missed classes", systemImage: "eye.slash.fill")
            .font(.caption2.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.orange.opacity(0.18), in: Capsule())
            .foregroundStyle(.orange)
            .accessibilityLabel("Opted out of missed-class posts")
    }
}

/// A rule failure, under the control that caused it.
struct InlineError: View {
    var message: String?

    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
                .transition(.opacity)
        }
    }
}

/// "3h ago", "Yesterday": short relative time for feed rows.
func relativeTime(_ date: Date, now: Date = .now) -> String {
    if now.timeIntervalSince(date) < 60 { return "just now" }
    return date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
}

/// Shown on social screens when there is no circle to talk to.
struct NoCircleView: View {
    var body: some View {
        ContentUnavailableView {
            Label("No circle yet", systemImage: "person.3.sequence.fill")
        } description: {
            Text("The feed, the Agreement and profiles live in your circle. Join or create one in Settings. To look around first, turn on Settings → Debug settings → Use fake data.")
        }
    }
}
