import SwiftUI
import PhotosUI
import UIKit
import AVFoundation

/// My profile picture: take one with the camera or pick one from the library, or remove it.
/// Made small and square (`ProfilePicture`), kept on this phone and sent to every Crew I'm in
/// (`SocialModel.setProfilePicture`). Without one, everyone sees the plain silhouette.
struct ProfilePictureEditor: View {
    /// Off where my avatar is already on screen (my profile).
    var showsAvatar = true

    @State private var pickerItem: PhotosPickerItem?
    @State private var takingPhoto = false
    @State private var errorText: String?
    /// The picked photo is on its way (it can be in iCloud).
    @State private var loading = false

    private var store: ProfilePictureStore { ProfilePictureStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                if showsAvatar {
                    Avatar(image: ProfilePictureCache.shared.mine, size: 64)
                }
                VStack(alignment: .leading, spacing: 10) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        HStack(spacing: 8) {
                            Label(loading ? "Getting your photo…" : "Choose a photo", systemImage: "photo.on.rectangle")
                            if loading { ProgressView() }
                        }
                    }
                    .disabled(loading)
                    if ProfileCamera.isAvailable {
                        Button(action: takePhoto) {
                            Label("Take a photo", systemImage: "camera")
                        }
                    }
                    if store.data != nil {
                        Button(role: .destructive) {
                            SocialModel.shared.setProfilePicture(nil)
                            Feedback.shared.done("Picture removed")
                        } label: {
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
            loading = true
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                loading = false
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

    private func takePhoto() {
        if let standIn = ProfileCamera.standIn {
            use(standIn)
        } else if ProfileCamera.isRefused {
            errorText = "Tendance can’t use the camera. Turn it on in the iPhone’s Settings, or pick a photo."
            Haptics.warning()
        } else {
            takingPhoto = true
        }
    }

    private func use(_ image: UIImage?) {
        guard let image, let jpeg = ProfilePicture.make(from: image) else {
            errorText = "That picture couldn't be used. Try another one."
            Haptics.warning()
            return
        }
        errorText = nil
        SocialModel.shared.setProfilePicture(jpeg)
        Feedback.shared.done("New picture saved")
    }
}

/// The phone's camera, for a profile picture only.
enum ProfileCamera {
    /// End-to-end tests: the picture it "takes" (simulators have no camera).
    @MainActor static var standIn: UIImage?

    @MainActor static var isAvailable: Bool { standIn != nil || UIImagePickerController.isSourceTypeAvailable(.camera) }

    /// Turned off for Tendance in the iPhone's Settings: the system camera would only show black.
    @MainActor static var isRefused: Bool {
        guard standIn == nil else { return false }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }
}

/// The system camera, for a profile picture only (class photos use the in-app camera).
struct CameraPicker: UIViewControllerRepresentable {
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
