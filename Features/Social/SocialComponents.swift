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

/// The Verified ✓ seal: the class was seen by location **and** has an in-class photo. Shape and
/// text, never colour alone.
struct VerifiedSeal: View {
    var body: some View {
        Label("Verified", systemImage: "checkmark.seal.fill")
            .font(.caption.weight(.bold))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .foregroundStyle(.primary)
            .rotationEffect(.degrees(-3))
            .accessibilityLabel("Verified: location and photo")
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
