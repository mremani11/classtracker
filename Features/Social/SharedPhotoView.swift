import SwiftUI
import UIKit
import ClassDomain

/// A shared photo, filling its frame. Made-up photos of fake data mode are drawn (`StandInArt`); a real
/// photo that can't be loaded says so with a plain icon.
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
                image = await SocialModel.shared.image(photoID, in: crewID)
                loadedID = photoID
            }
    }
}

/// One of my own photos (the calendar): from the archive on this phone.
struct MyPhotoView: View {
    var photoID: String
    var label: String
    var crop: StandInArt.Crop = .square

    var body: some View {
        Color.clear
            .overlay {
                if let image = Self.image(photoID, label: label, crop: crop) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Theme.raised
                }
            }
            .clipped()
    }

    /// The small variant from my archive, or the drawing for a made-up photo.
    @MainActor
    static func image(_ photoID: String, label: String, crop: StandInArt.Crop) -> UIImage? {
        let store = PhotoStore.shared
        if let record = store.record(id: photoID) ?? store.record(sharedPhotoID: photoID) {
            return store.thumbnail(for: record)
        }
        return SocialModel.shared.isFake ? StandInArt.classroom(label, crop: crop) : nil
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
            selfie = SocialModel.shared.cachedImage("\(photoID)|selfie")
            if selfie == nil { selfie = await SocialModel.shared.selfie(photoID, in: crewID) }
            onLoad(selfie != nil)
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
