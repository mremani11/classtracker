import SwiftUI
import UIKit

// A class photo with the selfie taken with it as a separate, rounded picture in its corner (stage 5).
// The two are never merged into one image, so every screen places the selfie where it fits.
//
//   PhotoWithSelfie(photo: image, selfie: selfie)             both pictures at hand
//   photo.overlay(alignment: .topTrailing) {                  a shared photo: loads its selfie, and
//       SharedSelfie(photoID: id, crewID: crew).padding(12)   shows nothing when there is none
//   }
//   SelfieInset { ... }                                       only the frame (the camera's live selfie)

/// The small picture's frame: 82 × 108 with a white border, as in the mockups (Stories and the reel use
/// 76 × 100: `height: 100`).
struct SelfieInset<Content: View>: View {
    var height: CGFloat = 108
    @ViewBuilder var content: Content

    static var aspect: CGFloat { 82.0 / 108.0 }
    static func width(height: CGFloat) -> CGFloat { (height * aspect).rounded() }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: height * 22 / 108, style: .continuous)
        Color.black
            .overlay { content }
            .frame(width: Self.width(height: height), height: height)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white, lineWidth: 2) }
    }
}

extension SelfieInset where Content == SelfieImage {
    init(_ image: UIImage, height: CGFloat = 108) {
        self.init(height: height) { SelfieImage(image: image) }
    }
}

struct SelfieImage: View {
    let image: UIImage

    var body: some View { Image(uiImage: image).resizable().scaledToFill() }
}

/// A photo filling its frame, with its selfie (if it has one) in the top right corner.
struct PhotoWithSelfie: View {
    var photo: UIImage
    var selfie: UIImage?
    var selfieHeight: CGFloat = 108
    /// From the top and right edges to the selfie.
    var selfiePadding = EdgeInsets(top: 16, leading: 0, bottom: 0, trailing: 16)

    var body: some View {
        Color.black
            .overlay { Image(uiImage: photo).resizable().scaledToFill() }
            .clipped()
            .overlay(alignment: .topTrailing) {
                if let selfie { SelfieInset(selfie, height: selfieHeight).padding(selfiePadding) }
            }
    }
}

/// The selfie of a shared photo, as an inset. Loads it once (from this phone when the photo is mine) and
/// shows nothing for a photo without one.
struct SharedSelfie: View {
    let photoID: String
    /// The Crew the photo is in; nil = the one on screen.
    var crewID: String?
    var height: CGFloat = 108

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.clear.frame(width: 0, height: 0)   // something to hang the loading on
            if let image {
                SelfieInset(image, height: height)
                    .accessibilityElement()
                    .accessibilityLabel("Selfie taken with the photo")
                    .accessibilityAddTraits(.isImage)
            }
        }
        .task(id: photoID) {
            image = nil
            let loaded = await SocialModel.shared.selfie(photoID, in: crewID)
            if !Task.isCancelled { image = loaded }
        }
    }
}
