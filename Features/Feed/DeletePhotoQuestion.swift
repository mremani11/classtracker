import SwiftUI

extension View {
    /// Asks before my photo goes from every Crew that has it: what goes, what stays, and that it can't be undone.
    func deletePhotoQuestion(_ photo: Binding<SocialModel.PhotoToDelete?>,
                             delete: @escaping @MainActor (SocialModel.PhotoToDelete) -> Void) -> some View {
        questions {
            $0.alert("Delete this photo?",
                     isPresented: Binding(get: { photo.wrappedValue != nil }, set: { if !$0 { photo.wrappedValue = nil } }),
                     presenting: photo.wrappedValue) { asked in
                Button("Delete", role: .destructive) { delete(asked) }
                Button("Cancel", role: .cancel) {}
            } message: { asked in
                Text(asked.message)
            }
        }
    }
}
