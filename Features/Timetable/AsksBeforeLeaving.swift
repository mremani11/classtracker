import SwiftUI

extension View {
    /// While there are unsaved changes: the sheet this is in can't be swiped away, and the way back asks
    /// "Discard your changes?" first. Without changes nothing is asked.
    ///
    /// - Parameter below: the screen under this one has unsaved changes, which a swipe would lose too.
    func asksBeforeLeaving(_ hasChanges: Bool, below: Bool = false, what: String = "Your changes aren’t saved yet.") -> some View {
        modifier(AsksBeforeLeaving(hasChanges: hasChanges, below: below, what: what))
    }

    /// The question itself, for a view with a Cancel button of its own.
    func discardQuestion(isPresented: Binding<Bool>, what: String = "Your changes aren’t saved yet.",
                         onDiscard: @escaping () -> Void) -> some View {
        questions {
            $0.alert("Discard your changes?", isPresented: isPresented) {
                Button("Discard", role: .destructive, action: onDiscard)
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text(what)
            }
        }
    }
}

private struct AsksBeforeLeaving: ViewModifier {
    var hasChanges: Bool
    var below: Bool
    var what: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.hasPlainBack) private var hasPlainBack
    @State private var asking = false

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(hasChanges || below)
            // Going back can't ask: neither the arrow, nor the swipe from the edge.
            .navigationBarBackButtonHidden(hasChanges || hasPlainBack)
            .preference(key: AsksOnTheWayBack.self, value: hasChanges)
            .toolbar {
                if hasChanges {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { asking = true }
                    }
                }
            }
            .discardQuestion(isPresented: $asking, what: what) { dismiss() }
    }
}
