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
    /// The badge its author put on it, drawn on it.
    var badge: Sticker?
    /// For full-size views (`fullScreen`): my own photo then comes from the archive, this sharp
    /// (`SocialModel.image`). Nil for small ones.
    var sharpUpTo: Int?

    /// The screen's height in pixels.
    static var fullScreen: Int { Int(UIScreen.main.nativeBounds.height) }

    @State private var loaded = LoadedPhoto()
    @Environment(\.isPageOnScreen) private var isOnScreen

    /// A photo's badge, and what's drawn around it here.
    struct Sticker {
        var kind: BadgeKind
        var position: BadgePosition
        var size: CGFloat
        var selfie: SelfieSpot?
        /// What's over the photo's upper and lower edge (`BadgeOnPhoto`).
        var top: CGFloat
        var bottom: CGFloat

        /// Nil: no badge on it. `selfie`: where its selfie is drawn, when it has one.
        init?(_ item: FeedItem, size: CGFloat, selfie: SelfieSpot? = nil, top: CGFloat = 0, bottom: CGFloat = 0) {
            guard let kind = item.badge else { return nil }
            self.kind = kind
            position = item.shownBadgePosition
            self.size = size
            self.selfie = selfie
            self.top = top
            self.bottom = bottom
        }
    }

    var body: some View {
        let shown = loaded.image(of: photoID) ?? SocialModel.shared.cachedImage(photoID)
        // The picture never decides the size: the frame does.
        Color.clear
            .overlay {
                if let image = shown {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if SocialModel.shared.isFake {
                    Image(uiImage: StandInArt.classroom(label, crop: crop)).resizable().scaledToFill()
                } else {
                    ZStack {
                        Theme.raised
                        if loaded.isDone(photoID) {
                            Image(systemName: "photo").font(.system(size: 22)).foregroundStyle(Theme.inkFaint)
                        } else {
                            ProgressView().tint(Theme.inkMute)
                        }
                    }
                }
            }
            .clipped()
            .contentShape(Rectangle())   // clipping only hides what sticks out: it would still catch taps
            .overlay {
                // Only once the photo is here: its shape says where the badge goes. (A made-up one has none.)
                if let badge, shown != nil || SocialModel.shared.isFake {
                    GeometryReader { geo in
                        BadgeOnPhoto(kind: badge.kind, position: badge.position, photoSize: shown?.size, size: badge.size,
                                     clearOf: badge.selfie?.frame(in: geo.size), top: badge.top, bottom: badge.bottom)
                    }
                    .allowsHitTesting(false)
                }
            }
            .task(id: PhotoWish(photoID: photoID, isOnScreen: isOnScreen)) {
                if loaded.isDone(photoID), loaded.image(of: photoID) != nil { return }
                let social = SocialModel.shared
                if sharpUpTo != nil, let small = await social.smallFirst(photoID), !Task.isCancelled {
                    loaded = LoadedPhoto(photoID: photoID, image: small, isDone: false)
                }
                var failed = 0
                while !Task.isCancelled {
                    // The sharp one has the same shape, so it takes the small one's place without a jump.
                    let image = await social.image(photoID, in: crewID, sharpUpTo: sharpUpTo)
                    guard !Task.isCancelled else { return }   // another photo's turn by now
                    loaded = LoadedPhoto(photoID: photoID, image: image, isDone: true)
                    // A made-up photo has no picture to wait for.
                    if image != nil || SocialModel.shared.isFake || !isOnScreen { return }
                    try? await Task.sleep(for: .seconds(RetryDelay.seconds(after: failed)))
                    failed += 1
                }
            }
    }
}

/// What a photo's view has loaded, and of which photo: a view goes on to other photos, and one's picture must
/// never stand for another.
struct LoadedPhoto {
    private var photoID: String?
    private var picture: UIImage?
    private var isLast = false

    init() {}

    /// `isDone`: false while a sharper one is still being read. No image: it couldn't be loaded.
    init(photoID: String, image: UIImage?, isDone: Bool) {
        self.photoID = photoID
        picture = image
        isLast = isDone
    }

    func image(of id: String) -> UIImage? { photoID == id ? picture : nil }
    func isDone(_ id: String) -> Bool { photoID == id && isLast }
}

/// A photo to load. On a page beside the one on screen it's asked for once; coming on screen asks again.
private struct PhotoWish: Hashable {
    var photoID: String
    var isOnScreen: Bool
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
            .contentShape(Rectangle())
            .task(id: photoID) {
                image = nil
                image = await MyPhotos.load(photoID)
            }
    }
}

/// Where a screen draws a photo's selfie: from the top and the right edge of the photo's view.
struct SelfieSpot: Equatable {
    var height: CGFloat
    var top: CGFloat
    var trailing: CGFloat = 16

    func frame(in size: CGSize) -> CGRect {
        let width = SelfieInset<EmptyView>.width(height: height)
        return CGRect(x: size.width - trailing - width, y: top, width: width, height: height)
    }
}

/// The selfie taken with a friend's photo (`SelfieInset`), `height` high. Nothing while there is none; like the
/// photo, it's asked for again while it couldn't be loaded.
struct PhotoSelfie: View {
    var photoID: String
    var crewID: String?
    var height: CGFloat
    /// Told when a selfie is there, so a badge can make room.
    var onLoad: (Bool) -> Void = { _ in }

    @State private var selfie: UIImage?
    @Environment(\.isPageOnScreen) private var isOnScreen

    var body: some View {
        ZStack {
            if let selfie {
                SelfieInset(selfie, height: height).transition(.opacity)
            }
        }
        .task(id: PhotoWish(photoID: photoID, isOnScreen: isOnScreen)) {
            let social = SocialModel.shared
            selfie = social.cachedImage("\(photoID)|selfie")
            onLoad(selfie != nil)
            var failed = 0
            while selfie == nil, !Task.isCancelled {
                // It comes with the photo: while that isn't here, "none" may just mean "not loaded".
                let photoIsHere = social.isFake || social.cachedImage(photoID) != nil
                selfie = await social.selfie(photoID, in: crewID)
                onLoad(selfie != nil)
                if selfie != nil || photoIsHere || !isOnScreen { return }
                try? await Task.sleep(for: .seconds(RetryDelay.seconds(after: failed)))
                failed += 1
            }
        }
        .accessibilityHidden(true)
    }
}
