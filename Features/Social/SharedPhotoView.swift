import SwiftUI
import UIKit
import ClassDomain

/// A shared photo, filling its frame. Made-up photos of fake data mode are drawn (`StandInArt`); a real
/// photo that can't be loaded says so with a plain icon, and is asked for again while it's on screen.
struct SharedPhotoView: View {
    let photoID: String
    /// The class, for the drawing and for what a missing photo is called.
    var label: String
    /// The Crew it was posted to; nil: the one on screen.
    var crewID: String?
    var crop: StandInArt.Crop = .story

    @State private var image: UIImage?
    @State private var loadedID: String?

    var body: some View {
        // The picture never decides the size: the frame does.
        Color.clear
            .overlay {
                if let image = image ?? SocialModel.shared.cachedImage(photoID) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if SocialModel.shared.isFake {
                    Image(uiImage: StandInArt.classroom(label, crop: crop)).resizable().scaledToFill()
                } else {
                    ZStack {
                        Theme.raised
                        if loadedID == photoID {
                            Image(systemName: "photo").font(.system(size: 22)).foregroundStyle(Theme.inkFaint)
                        } else {
                            ProgressView().tint(Theme.inkMute)
                        }
                    }
                }
            }
            .clipped()
            .task(id: photoID) {
                image = nil
                var failed = 0
                while !Task.isCancelled {
                    image = await SocialModel.shared.image(photoID, in: crewID)
                    loadedID = photoID
                    // A made-up photo has no picture to wait for.
                    if image != nil || SocialModel.shared.isFake { return }
                    try? await Task.sleep(for: .seconds(RetryDelay.seconds(after: failed)))
                    failed += 1
                }
            }
    }
}

/// My own photos as small pictures for the calendar, decoded once and off the main thread.
@MainActor
enum MyPhotos {
    private static let cache = NSCache<NSString, UIImage>()

    private static func record(_ photoID: String) -> PhotoRecord? {
        PhotoStore.shared.record(id: photoID) ?? PhotoStore.shared.record(sharedPhotoID: photoID)
    }

    /// What can be drawn right now: the picture if it was loaded before, or the drawing for a made-up one.
    static func ready(_ photoID: String, label: String, crop: StandInArt.Crop) -> UIImage? {
        if let cached = cache.object(forKey: photoID as NSString) { return cached }
        return SocialModel.shared.isFake && record(photoID) == nil ? StandInArt.classroom(label, crop: crop) : nil
    }

    /// Big enough for a square, or a photo's first moment full screen.
    static func load(_ photoID: String) async -> UIImage? {
        if let cached = cache.object(forKey: photoID as NSString) { return cached }
        guard let record = record(photoID),
              let image = await PhotoFiles.image(at: PhotoStore.shared.fileURL(for: record, variant: .share), maxPixels: 480)
        else { return nil }
        cache.setObject(image, forKey: photoID as NSString)
        return image
    }
}

/// One of my own photos (the calendar): from the archive on this phone.
struct MyPhotoView: View {
    var photoID: String
    var label: String
    var crop: StandInArt.Crop = .square

    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image = image ?? MyPhotos.ready(photoID, label: label, crop: crop) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Theme.raised
                }
            }
            .clipped()
            .task(id: photoID) {
                image = nil
                image = await MyPhotos.load(photoID)
            }
    }
}

/// The selfie taken with a photo, as a rounded inset. Nothing while there is none.
struct SelfieInset: View {
    var photoID: String
    var crewID: String?
    var width: CGFloat = 66
    /// Told when a selfie is there, so a badge can make room.
    var onLoad: (Bool) -> Void = { _ in }

    @State private var selfie: UIImage?

    var body: some View {
        ZStack {
            if let selfie {
                Image(uiImage: selfie)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: width * 4 / 3)
                    .clipShape(RoundedRectangle(cornerRadius: width * 0.27, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: width * 0.27, style: .continuous).strokeBorder(.white, lineWidth: 2))
                    .transition(.opacity)
            }
        }
        .task(id: photoID) {
            let social = SocialModel.shared
            selfie = social.cachedImage("\(photoID)|selfie")
            onLoad(selfie != nil)
            var failed = 0
            while selfie == nil, !Task.isCancelled {
                // It comes with the photo: while that isn't here, "none" may just mean "not loaded".
                let photoIsHere = social.isFake || social.cachedImage(photoID) != nil
                selfie = await social.selfie(photoID, in: crewID)
                onLoad(selfie != nil)
                if selfie != nil || photoIsHere { return }
                try? await Task.sleep(for: .seconds(RetryDelay.seconds(after: failed)))
                failed += 1
            }
        }
        .accessibilityHidden(true)
    }
}

/// The badge its author put on a photo (stage 8 sets it), at its place on the photo.
struct PhotoBadge: View {
    var item: FeedItem
    /// The photo has a selfie inset in the corner where a badge without a place goes.
    var hasSelfie = false
    var size: CGFloat = 92

    var body: some View {
        if let kind = item.badge {
            GeometryReader { geo in
                let at = item.shownBadgePosition
                let y = item.badgePosition == nil && hasSelfie ? 0.45 : at.y
                BadgeTile(kind: kind, size: size, tilt: 8)
                    .padding(size * 0.05)
                    .background(.white, in: RoundedRectangle(cornerRadius: size * 0.4, style: .continuous).rotation(.degrees(8)))
                    .position(x: min(max(size * 0.6, geo.size.width * at.x), geo.size.width - size * 0.6), y: geo.size.height * y)
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Badge: \(BadgeCopy.title(kind))")
        }
    }
}
