import SwiftUI
import ClassDomain

/// My name and picture, the same in every Crew. From Me and from Settings.
struct NameAndPhotoView: View {
    @State private var name = SyncProvider.shared.displayName
    @State private var busy = false
    @State private var error: String?

    /// The name friends see: the one saved here, or the made-up one with fake data.
    @MainActor
    static var shownName: String {
        SocialModel.shared.isFake ? (SocialModel.shared.me?.displayName ?? "") : SyncProvider.shared.displayName
    }

    var body: some View {
        Form {
            Section {
                ProfilePictureEditor()
            } header: {
                Text("Picture")
            } footer: {
                Text("Shown next to your name in every Crew. Without one, friends see a plain silhouette.")
            }
            .cardRows()
            Section {
                TextField("Your name", text: $name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(save)
                if name != SyncProvider.shared.displayName {
                    Button(action: save) {
                        HStack(spacing: 8) {
                            Text(busy ? "Saving…" : "Save name")
                            if busy { ProgressView() }
                        }
                    }
                    .disabled(busy || CircleNames.displayName(name) == nil)
                }
                InlineError(message: error)
            } header: {
                Text("Name")
            } footer: {
                Text(SocialModel.shared.isFake ? "You’re looking at example people, so you still show as \(Self.shownName) for now."
                                               : "What your friends see, in every Crew.")
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Name and picture")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func save() {
        guard name != SyncProvider.shared.displayName, CircleNames.displayName(name) != nil else { return }
        busy = true
        Task {
            do {
                try await SyncProvider.shared.saveDisplayName(name)
                name = SyncProvider.shared.displayName
                error = nil
                Feedback.shared.done("Name saved")
            } catch {
                self.error = error.localizedDescription
                Haptics.warning()
            }
            busy = false
        }
    }
}
