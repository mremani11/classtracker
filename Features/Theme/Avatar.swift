import SwiftUI
import UIKit

/// A person's round picture. Profile pictures arrive in stage 3; until then (and whenever a
/// person has none) it's a neutral head-and-shoulders silhouette. Never initials.
struct Avatar: View {
    var image: UIImage? = nil
    var size: CGFloat = 36

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                AvatarSilhouette()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// Head and shoulders on `raised`, drawn like the mockups' stand-in pictures (head at 50% / 40%
/// with a 21% radius, shoulders an ellipse rising from below the bottom edge).
private struct AvatarSilhouette: View {
    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                Theme.raised
                Circle()
                    .fill(Theme.line)
                    .frame(width: s * 0.42, height: s * 0.42)
                    .position(x: geo.size.width / 2, y: s * 0.40)
                Ellipse()
                    .fill(Theme.line)
                    .frame(width: s * 1.2, height: s * 0.92)
                    .position(x: geo.size.width / 2, y: s * 1.04)
            }
        }
    }
}
