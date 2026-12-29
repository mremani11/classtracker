import SwiftUI

/// The words for leaving a Crew and for being taken out of one.
enum CrewLeavingText {
    static let leave = "Nothing is posted, and this Crew stops seeing your classes and photos.\n\n"
        + "Delete: your photos, comments, reactions and classes there are gone for good. Without a connection that happens the next time "
        + "you open the app with one.\n\n"
        + "Keep: they’re back if you join again with the code.\n\n"
        + "Changes you suggested and your votes stay there. Nothing on this phone is deleted."

    static let remove = "They’re out of the Crew and out of the bet, and nobody here sees their classes and photos any more. "
        + "Anyone with the invite code can still join, so they can come back with it."

    static let removed = "You were taken off its list. The Crew doesn’t see your classes and photos any more. "
        + "Everything on this phone is still here."
}

private struct RemovedNotice: ViewModifier {
    private var provider: SyncProvider { SyncProvider.shared }

    func body(content: Content) -> some View {
        content.alert("You’re no longer in \(provider.removedFrom.first ?? "a Crew")",
                      isPresented: Binding(get: { !provider.removedFrom.isEmpty }, set: { if !$0 { provider.readRemoval() } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(CrewLeavingText.removed)
        }
    }
}

extension View {
    /// Says once that somebody took me out of a Crew.
    func saysRemovals() -> some View { modifier(RemovedNotice()) }
}
