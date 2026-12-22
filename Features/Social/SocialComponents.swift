import SwiftUI
import UIKit
import ClassDomain

/// Small pieces every social screen shares: avatars, the circle palette, haptics, the
/// opt-out badge and inline error text.

enum CirclePalette {
    /// Muted "class photo" tones from the mockups (BIO blue, ECON brown, STAT green, CHEM orange,
    /// plum, and their lighter pairs). Only used for stand-in photo art, never for status.
    static let colors: [Color] = ([0x3D6B8A, 0x94592F, 0x5E7E48, 0xB0633F, 0x80567A,
                                   0x7FA9C2, 0xC78A58, 0x93B075, 0xDC9A72, 0xB487AD] as [UInt32])
        .map { Color(uiColor: UIColor(hex: $0)) }

    /// The same colour for a member on every screen and every phone.
    static func color(for memberID: String) -> Color { StableHash.pick(colors, for: memberID) }
}

/// A member's picture. Nobody has one until stage 3 adds profile pictures, so this is the shared
/// `Avatar` placeholder silhouette (never initials). `memberID` and `name` stay so the picture can
/// be looked up here later without touching the call sites.
struct MemberAvatar: View {
    var memberID: String
    var name: String
    var size: CGFloat = 36

    var body: some View {
        Avatar(size: size)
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
            .font(.figtree(.caption, .bold))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Theme.accent, in: Capsule())
            .foregroundStyle(Theme.onAccent)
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
                .font(.figtree(.footnote))
                .foregroundStyle(Theme.accentLine)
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
