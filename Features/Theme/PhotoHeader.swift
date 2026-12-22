import SwiftUI

/// A photo across the top of a screen (Home's newest photo, a friend's page): 34 pt rounded
/// bottom corners, a dark gradient up to 80% black at the bottom, and white text on it. It looks
/// the same in light and dark.
///
///     PhotoHeader(height: 452) { SharedPhotoView(...) } overlay: { Text("BIO 201") }
struct PhotoHeader<Photo: View, Overlay: View>: View {
    var height: CGFloat
    @ViewBuilder var photo: Photo
    @ViewBuilder var overlay: Overlay

    static var cornerRadius: CGFloat { 34 }

    var body: some View {
        // The text takes part in sizing, so with a very large text size the header grows
        // instead of clipping it; `height` is the minimum.
        ZStack(alignment: .bottomLeading) {
            Color.black
                .overlay { photo }
                .overlay { Theme.photoScrim }
                .clipped()
            overlay
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.top, 60)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: height)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: Self.cornerRadius,
                                          bottomTrailingRadius: Self.cornerRadius,
                                          style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}
