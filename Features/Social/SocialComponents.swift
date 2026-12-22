import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// Small pieces every social screen shares: avatars, haptics, inline error text.

/// A member's round profile picture (`SocialModel.profilePicture`), or a silhouette in their own muted
/// colour when they have none (never initials).
struct MemberAvatar: View {
    var memberID: String
    var name: String
    var size: CGFloat = 36

    var body: some View {
        let data = SocialModel.shared.profilePicture(memberID)
        if let image = ProfilePictureCache.shared.image(for: memberID, data: data) {
            Avatar(image: image, size: size)
        } else {
            PersonSilhouette(memberID: memberID)
                .frame(width: size, height: size)
                .clipShape(Circle())
                .accessibilityHidden(true)
        }
    }
}

/// Picks the Crew on screen (the bet): a menu of plain Crew names. Shows nothing unless I'm in two or
/// more Crews.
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
        }
    }
}

@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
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

/// "3h ago", "Yesterday": short relative time for rows.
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
            Text("Photos, the board and the bet live in your Crew. Join or start one in Me → Settings.")
        }
    }
}
