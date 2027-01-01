import SwiftUI

/// The words for leaving a Crew and for being taken out of one.
enum CrewLeavingText {
    /// Short, so that it's read. Exactly what goes and what stays: docs/firebase.md, "Leaving".
    static let leave = "This Crew stops seeing your classes and photos.\n\n"
        + "Delete: everything you put there goes for good, except changes you suggested and your votes. If you join again, you sign "
        + "the bet again.\n\n"
        + "Keep: it’s back if you join again.\n\n"
        + "Nothing on this phone is deleted. Offline, this happens once you’re back online and open the app."

    static let remove = "They’re out of the Crew and out of the bet, and nobody here sees their classes and photos any more. "
        + "The Crew gets a new invite code: old invites stop working, and they can only come back with the new one."

    static let changeCode = "Old invites stop working. Everyone in the Crew stays in. Send the new code to friends who haven’t joined yet."

    static let removed = "You were taken off its list. The Crew doesn’t see your classes and photos any more. "
        + "Everything on this phone is still here.\n\n"
        + "What you put there is still stored. Delete it, or keep it in case you join again. Offline, deleting happens once you’re "
        + "back online and open the app."
}

private struct RemovedNotice: ViewModifier {
    private var provider: SyncProvider { SyncProvider.shared }

    func body(content: Content) -> some View {
        content.questions {
            $0.alert("You’re no longer in \(provider.removedFrom.first?.groupName ?? "a Crew")",
                     isPresented: Binding(get: { !provider.removedFrom.isEmpty }, set: { if !$0 { provider.readRemoval() } }),
                     presenting: provider.removedFrom.first) { removal in
                Button("Delete my things there", role: .destructive) { provider.deleteThings(after: removal) }
                Button("Keep them there", role: .cancel) {}
            } message: { _ in
                Text(CrewLeavingText.removed)
            }
        }
    }
}

extension View {
    /// Says once that somebody took me out of a Crew.
    func saysRemovals() -> some View { modifier(RemovedNotice()) }
}
