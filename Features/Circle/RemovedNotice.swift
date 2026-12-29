import SwiftUI

/// The words for leaving a Crew and for being taken out of one.
enum CrewLeavingText {
    static let leave = "Nothing is posted, and this Crew stops seeing your classes and photos. If you’re offline, that and any deleting "
        + "happen once you’re back online and open the app.\n\n"
        + "Delete: your photos, posts, comments, reactions, classes and signature there go for good. If you join again, you start "
        + "with nothing and sign the bet again.\n\n"
        + "Keep: they’re back if you join again with the code.\n\n"
        + "Changes you suggested and your votes stay there. Nothing on this phone is deleted."

    static let remove = "They’re out of the Crew and out of the bet, and nobody here sees their classes and photos any more. "
        + "Anyone with the invite code can still join, so they can come back with it."

    static let removed = "You were taken off its list. The Crew doesn’t see your classes and photos any more. "
        + "Everything on this phone is still here.\n\n"
        + "What you put there is still stored: delete your photos, posts, comments, reactions, classes and signature, or keep them in case you "
        + "join again. If you’re offline, deleting happens once you’re back online and open the app."
}

private struct RemovedNotice: ViewModifier {
    private var provider: SyncProvider { SyncProvider.shared }

    func body(content: Content) -> some View {
        content.alert("You’re no longer in \(provider.removedFrom.first?.groupName ?? "a Crew")",
                      isPresented: Binding(get: { !provider.removedFrom.isEmpty }, set: { if !$0 { provider.readRemoval() } }),
                      presenting: provider.removedFrom.first) { removal in
            Button("Delete my things there", role: .destructive) { provider.deleteThings(after: removal) }
            Button("Keep them there", role: .cancel) {}
        } message: { _ in
            Text(CrewLeavingText.removed)
        }
    }
}

extension View {
    /// Says once that somebody took me out of a Crew.
    func saysRemovals() -> some View { modifier(RemovedNotice()) }
}
