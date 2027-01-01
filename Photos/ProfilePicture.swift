import UIKit
import Observation

/// Profile pictures: from the camera or the photo library (the "in-app camera only" rule is for
/// class photos), made small and square, kept on this phone and sent to my member doc in every
/// Crew (`SyncService.setProfilePicture`). Shown by `MemberAvatar` wherever a person appears.
enum ProfilePicture {
    /// Side of the square, in pixels.
    static let side: CGFloat = 160
    /// Most bytes the phone sends (the rules allow `FirestoreLayout.maxProfilePictureBytes`).
    static let maxBytes = 20_000

    /// A centred square crop, at most `side` pixels, as a JPEG of at most `maxBytes`. Nil if the
    /// image can't be read.
    static func make(from image: UIImage) -> Data? {
        let square = squareCrop(image)
        return PhotoProcessing.compress(square, targetBytes: maxBytes, maxDimension: side)
    }

    /// The same square, sharp enough for the big seat of the joining screens. Only shown, never saved or sent.
    static func large(from image: UIImage) -> UIImage {
        let size = PhotoProcessing.pixelSize(image)
        let edge: CGFloat = 540, scale = edge / max(1, min(size.width, size.height))
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: edge, height: edge), format: format).image { _ in
            image.draw(in: CGRect(origin: CGPoint(x: (edge - drawn.width) / 2, y: (edge - drawn.height) / 2), size: drawn))
        }
    }

    /// Bytes another phone may show (non-empty and within the cap the rules allow).
    static func isAcceptable(_ data: Data) -> Bool {
        !data.isEmpty && data.count <= FirestoreLayout.maxProfilePictureBytes
    }

    /// The largest centred square, drawn upright (EXIF orientation applied), at scale 1.
    static func squareCrop(_ image: UIImage) -> UIImage {
        let size = PhotoProcessing.pixelSize(image)
        let edge = max(1, min(size.width, size.height).rounded(.down))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let origin = CGPoint(x: -((size.width - edge) / 2).rounded(), y: -((size.height - edge) / 2).rounded())
        return UIGraphicsImageRenderer(size: CGSize(width: edge, height: edge), format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: size))
        }
    }
}

/// My profile picture on this phone (Application Support, not the App Group: nothing else reads it),
/// so it can be sent again to a Crew I join later.
@MainActor
@Observable
final class ProfilePictureStore {
    static let shared = ProfilePictureStore()

    private(set) var data: Data?
    private let url: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Profile", isDirectory: true)) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("picture.jpg")
        data = try? Data(contentsOf: url)
    }

    /// Before the phone was first unlocked the file can't be read (`SyncProvider.readSavedAgain`).
    func readAgain() {
        if data == nil, let saved = try? Data(contentsOf: url) { data = saved }
    }

    /// Saves (nil: removes) my picture.
    func set(_ jpeg: Data?) {
        if let jpeg {
            do {
                try jpeg.write(to: url, options: .atomic)
            } catch {
                TrackingLog.write("profile.picture_save_failed", ["err": "\(error)"])
            }
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        data = jpeg
    }
}

/// Decoded pictures, one per member, re-decoded only when the bytes change.
@MainActor
final class ProfilePictureCache {
    static let shared = ProfilePictureCache()

    /// The longest side a picture is decoded to; the app sends half of it.
    static let maxPixels = 2 * Int(ProfilePicture.side)
    /// My own picture (members are keyed by id; this can't clash).
    static let myKey = "\u{0}me"
    var mine: UIImage? { image(for: Self.myKey, data: ProfilePictureStore.shared.data) }

    private var entries: [String: (data: Data, image: UIImage)] = [:]

    func image(for memberID: String, data: Data?) -> UIImage? {
        guard let data, ProfilePicture.isAcceptable(data) else { return nil }
        if let entry = entries[memberID], entry.data == data { return entry.image }
        guard let image = PhotoFiles.image(data, maxPixels: Self.maxPixels) else { return nil }
        entries[memberID] = (data, image)
        return image
    }
}
