import SwiftUI
import PhotosUI
import UIKit

/// My profile picture: take one with the camera or pick one from the library, or remove it.
/// Made small and square (`ProfilePicture`), kept on this phone and sent to every Crew I'm in
/// (`SocialModel.setProfilePicture`). Without one, everyone sees the plain silhouette.
struct ProfilePictureEditor: View {
    /// Off where my avatar is already on screen (my profile).
    var showsAvatar = true

    @State private var pickerItem: PhotosPickerItem?
    @State private var takingPhoto = false
    @State private var errorText: String?

    private var store: ProfilePictureStore { ProfilePictureStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                if showsAvatar {
                    Avatar(image: ProfilePictureCache.shared.image(for: Self.cacheKey, data: store.data), size: 64)
                }
                VStack(alignment: .leading, spacing: 10) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("Choose a photo", systemImage: "photo.on.rectangle")
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { takingPhoto = true } label: {
                            Label("Take a photo", systemImage: "camera")
                        }
                    }
                    if store.data != nil {
                        Button(role: .destructive) { SocialModel.shared.setProfilePicture(nil) } label: {
                            Label("Remove picture", systemImage: "trash")
                        }
                    }
                }
                .buttonStyle(.borderless)
                .font(.figtree(.subheadline, .semibold))
            }
            InlineError(message: errorText)
        }
        .padding(.vertical, 4)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                pickerItem = nil
                use(data.flatMap { UIImage(data: $0) })
            }
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            CameraPicker { image in
                takingPhoto = false
                if let image { use(image) }
            }
            .ignoresSafeArea()
        }
    }

    /// My own picture in `ProfilePictureCache` (members are keyed by id; this can't clash).
    private static let cacheKey = "\u{0}me"

    private func use(_ image: UIImage?) {
        guard let image, let jpeg = ProfilePicture.make(from: image) else {
            errorText = "That picture couldn't be used. Try another one."
            return
        }
        errorText = nil
        SocialModel.shared.setProfilePicture(jpeg)
        Haptics.success()
    }
}

/// The system camera, for a profile picture only (class photos use the in-app camera).
private struct CameraPicker: UIViewControllerRepresentable {
    var onFinish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if UIImagePickerController.isCameraDeviceAvailable(.front) { picker.cameraDevice = .front }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void

        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}
