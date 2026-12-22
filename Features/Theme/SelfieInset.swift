import SwiftUI
import UIKit

// The selfie taken with a class photo, as a separate, rounded picture in its corner (stage 5). The two are
// never merged into one image, so every screen places the selfie where it fits.
//
//   SelfieInset(selfie, height: 107)      a picture at hand
//   SelfieInset { ... }                   only the frame (the camera's live selfie)
//   PhotoSelfie(photoID:crewID:height:)   a shared photo's: loads it, shows nothing when there is none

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
