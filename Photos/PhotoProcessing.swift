import UIKit
import ImageIO
import ClassDomain

/// The two JPEGs kept for every photo.
struct ProcessedPhoto {
    /// At most 800 KB, for the private archive and the full-screen view.
    var archive: Data
    /// At most 110 KB, for my Crews (photos live inside Firestore docs there) and thumbnails.
    var share: Data
}

/// Cropping and compression. No UI state, safe off the main thread. Nothing is drawn on the picture:
/// the class and the time are kept in `PhotoRecord`, and screens show them (docs/design/README.md).
enum PhotoProcessing {
    /// The archive never leaves this iPhone. A photo fills the screen there, up to 2868 pixels high: at 1600
    /// pixels it was stretched to almost twice its size. Four classes a day come to about 16 MB a week.
    static let archiveTargetBytes = 800_000
    static let archiveMaxDimension: CGFloat = 2560
    /// Never more than this, also for a photo full of detail (`compress`): the server refuses anything over
    /// `PhotoBudget.maxMainBytes`, and all Crews together have 1 GiB (docs/firebase.md, "Free tier").
    static let shareTargetBytes = 110_000
    static let shareMaxDimension: CGFloat = 1080
    /// The selfie is only ever a small inset (108 pt high at most), so this is sharp at 3x.
    static let selfieMaxDimension: CGFloat = 400
    /// Width ÷ height of the inset (`SelfieInset`).
    static let selfieAspect: CGFloat = 3.0 / 4.0

    /// The camera's file as a picture, upright and no bigger than the archive keeps, without ever holding
    /// the full one in memory.
    static func keepable(_ data: Data) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: Int(archiveMaxDimension)]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return UIImage(data: data) }
        return UIImage(cgImage: image)
    }

    /// Resizes and compresses to both sizes.
    static func process(_ image: UIImage) -> ProcessedPhoto? {
        let base = resized(image, maxDimension: archiveMaxDimension)
        guard let archive = compress(base, targetBytes: archiveTargetBytes, maxDimension: archiveMaxDimension),
              let share = compress(base, targetBytes: shareTargetBytes, maxDimension: shareMaxDimension) else { return nil }
        return ProcessedPhoto(archive: archive, share: share)
    }

    /// The small picture in the corner: cropped to the inset's shape, about 20 KB
    /// (`PhotoBudget.targetSelfieBytes`, well under the cap the Crew's server allows).
    static func selfie(_ image: UIImage) -> Data? {
        let small = resized(image, maxDimension: selfieMaxDimension * 2)
        return compress(cropped(small, aspect: selfieAspect), targetBytes: PhotoBudget.targetSelfieBytes,
                        maxDimension: selfieMaxDimension)
    }

    /// The largest centred crop with this width ÷ height, drawn upright, at scale 1.
    static func cropped(_ image: UIImage, aspect: CGFloat) -> UIImage {
        let size = pixelSize(image)
        guard size.width >= 1, size.height >= 1 else { return image }
        var target = size
        if size.width / size.height > aspect {
            target.width = max(1, (size.height * aspect).rounded(.down))
        } else {
            target.height = max(1, (size.width / aspect).rounded(.down))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let origin = CGPoint(x: -((size.width - target.width) / 2).rounded(), y: -((size.height - target.height) / 2).rounded())
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: size))
        }
    }

    /// Scales down (never up) so the longer side is at most `maxDimension` pixels. Applies EXIF orientation.
    static func resized(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = pixelSize(image)
        let longest = max(size.width, size.height)
        let factor = longest > maxDimension ? maxDimension / longest : 1
        let target = CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// The best-quality JPEG of at most `targetBytes`: binary search on quality, shrinking the image
    /// by a quarter whenever even the lowest quality is too big. Nil only if nothing ≥ 64 px fits.
    static func compress(_ image: UIImage, targetBytes: Int, maxDimension: CGFloat) -> Data? {
        var dimension = min(maxDimension, max(pixelSize(image).width, pixelSize(image).height))
        while dimension >= 64 {
            let scaled = resized(image, maxDimension: dimension)
            if let floor = scaled.jpegData(compressionQuality: 0.1), floor.count <= targetBytes {
                var best = floor
                var lo: CGFloat = 0.1, hi: CGFloat = 0.9
                if let top = scaled.jpegData(compressionQuality: hi), top.count <= targetBytes { return top }
                for _ in 0..<6 {
                    let mid = (lo + hi) / 2
                    if let data = scaled.jpegData(compressionQuality: mid), data.count <= targetBytes {
                        best = data
                        lo = mid
                    } else {
                        hi = mid
                    }
                }
                return best
            }
            dimension = (dimension * 0.75).rounded(.down)
        }
        return nil
    }

    static func pixelSize(_ image: UIImage) -> CGSize {
        CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }
}
