import SwiftUI
import UIKit
import ImageIO

/// The user's screenshot on the check screen, to compare with what we read. It only lives as long as that
/// screen does: it isn't saved, logged or sent.
enum ScreenshotPicture {
    /// Large enough to read when zoomed in, small enough for memory: a photo can have 48 megapixels.
    private static let longestSide = 4096

    static func image(from data: Data) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: longestSide]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// "Check the days and times against your picture", with the picture beside it. A tap opens it full screen.
struct PictureCheckCard: View {
    var picture: UIImage

    @State private var showing = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button { showing = true } label: {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))
            layout {
                // The top of the picture: that's where the days are.
                Color.clear
                    .frame(width: 84, height: 84)
                    .overlay(alignment: .top) {
                        Image(uiImage: picture).resizable().scaledToFill().frame(width: 84, height: 84, alignment: .top)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line) }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Check the days and times against your picture")
                        .font(.figtree(.body, .semibold))
                        .foregroundStyle(Theme.ink)
                    Label("Open it", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.figtree(.subheadline, .semibold))
                        .foregroundStyle(Theme.accentLine)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Check the days and times against your picture")
        .accessibilityHint("Opens your picture full screen")
        .fullScreenCover(isPresented: $showing) { PictureViewer(picture: picture) }
    }
}

/// The picture full screen. Pinch or double-tap to zoom.
struct PictureViewer: View {
    var picture: UIImage

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZoomingPicture(picture: picture)
            .ignoresSafeArea()
            .background(Color.black.ignoresSafeArea())
            .overlay(alignment: .topTrailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.65), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.5)) }
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Close")
                .padding(16)
            }
            .accessibilityAction(.escape) { dismiss() }
            .statusBarHidden()
    }
}

private struct ZoomingPicture: UIViewRepresentable {
    var picture: UIImage

    func makeUIView(context: Context) -> ZoomView { ZoomView(picture: picture) }
    func updateUIView(_ view: ZoomView, context: Context) {}
}

/// A scroll view that starts with the whole picture and zooms up to its real size, or four times.
private final class ZoomView: UIScrollView, UIScrollViewDelegate {
    private let imageView: UIImageView
    private var fitted: CGSize = .zero

    init(picture: UIImage) {
        imageView = UIImageView(image: picture)
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .black
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "Your picture"
        imageView.accessibilityTraits = .image
        addSubview(imageView)
        let twice = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        twice.numberOfTapsRequired = 2
        addGestureRecognizer(twice)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = imageView.image?.size ?? .zero
        // Also after turning the phone.
        if bounds.size != fitted, bounds.width > 0, bounds.height > 0, size.width > 0, size.height > 0 {
            fitted = bounds.size
            minimumZoomScale = 1
            zoomScale = 1
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            imageView.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
            contentSize = imageView.frame.size
            maximumZoomScale = max(4, 1 / scale)
        }
        centre()
    }

    /// Smaller than the screen: in the middle.
    private func centre() {
        let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
        let insets = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != insets { contentInset = insets }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        let animated = !UIAccessibility.isReduceMotionEnabled
        guard zoomScale <= minimumZoomScale * 1.01 else { return setZoomScale(minimumZoomScale, animated: animated) }
        let point = tap.location(in: imageView), scale = min(maximumZoomScale, 3)
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: animated)
    }
}
