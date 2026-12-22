import SwiftUI
import UIKit
import ClassDomain
import ClassSync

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

/// A member's profile picture (`SocialModel.profilePicture`), or the shared `Avatar` placeholder
/// silhouette when they have none (never initials).
struct MemberAvatar: View {
    var memberID: String
    var name: String
    var size: CGFloat = 36

    var body: some View {
        let data = SocialModel.shared.profilePicture(memberID)
        Avatar(image: ProfilePictureCache.shared.image(for: memberID, data: data), size: size)
    }
}

/// Picks the Crew on screen (Home, the Feed, the bet): a menu of plain Crew names. Shows nothing
/// unless I'm in two or more Crews.
struct CrewSwitcher: View {
    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        let crews = social.crewChoices
        if crews.count > 1 {
            Menu {
                Picker("Crew", selection: Binding(
                    get: { social.selectedCrewID ?? "" },
                    set: { id in
                        Haptics.tap()
                        social.selectCrew(id)
                    })) {
                    ForEach(crews) { crew in
                        Text(crew.groupName).tag(crew.groupID)
                    }
                }
            } label: {
                Label("Switch Crew", systemImage: "person.2.circle")
                    .font(.figtree(.title3))
            }
            .accessibilityLabel("Switch Crew")
            .accessibilityIdentifier("crews.switcher")
        }
    }
}

@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

/// The Verified ✓ seal: the class has an in-class photo (location or not). Shape and text, never
/// colour alone.
struct VerifiedSeal: View {
    var body: some View {
        Label("Verified", systemImage: "checkmark.seal.fill")
            .font(.figtree(.caption, .bold))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Theme.accent, in: Capsule())
            .foregroundStyle(Theme.onAccent)
            .rotationEffect(.degrees(-3))
            .accessibilityLabel("Verified: in-class photo")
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
            Label("No Crew yet", systemImage: "person.3.sequence.fill")
        } description: {
            Text("The feed, the bet and profiles live in your Crew. Join or create one in Settings. To look around first, turn on Settings → Debug settings → Use fake data.")
        }
    }
}
