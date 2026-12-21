import UIKit

/// The two JPEGs kept for every photo.
struct ProcessedPhoto {
    /// ~200 KB, for the private archive and the full-screen view.
    var archive: Data
    /// ~60 KB, for the Firebase friends week (photos live inside Firestore docs there) and thumbnails.
    var share: Data
}

/// Stamping and compression. No UI state, safe off the main thread.
enum PhotoProcessing {
    static let archiveTargetBytes = 200_000
    static let archiveMaxDimension: CGFloat = 1600
    static let shareTargetBytes = 60_000
    static let shareMaxDimension: CGFloat = 720

    /// Resize, stamp class + date/time, then compress to both sizes.
    static func process(_ image: UIImage, className: String, takenAt: Date) -> ProcessedPhoto? {
        let base = resized(image, maxDimension: archiveMaxDimension)
        let stamped = stamp(base, lines: stampLines(className: className, takenAt: takenAt))
        guard let archive = compress(stamped, targetBytes: archiveTargetBytes, maxDimension: archiveMaxDimension),
              let share = compress(stamped, targetBytes: shareTargetBytes, maxDimension: shareMaxDimension) else { return nil }
        return ProcessedPhoto(archive: archive, share: share)
    }

    static func stampLines(className: String, takenAt: Date) -> [String] {
        [className, takenAt.formatted(date: .abbreviated, time: .shortened)]
    }

    /// Draws the lines on a dark bar along the bottom edge. Output has the same pixel size, scale 1.
    static func stamp(_ image: UIImage, lines: [String]) -> UIImage {
        let size = pixelSize(image)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            image.draw(in: CGRect(origin: .zero, size: size))
            let fontSize = max(14, min(size.width, size.height) * 0.04)
            let padding = fontSize * 0.6
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: UIColor.white,
            ]
            let text = lines.joined(separator: "\n") as NSString
            let textWidth = max(1, size.width - 2 * padding)
            let bounds = text.boundingRect(with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
                                           options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
            let barHeight = ceil(bounds.height) + 2 * padding
            let bar = CGRect(x: 0, y: size.height - barHeight, width: size.width, height: barHeight)
            UIColor.black.withAlphaComponent(0.45).setFill()
            ctx.fill(bar)
            text.draw(with: CGRect(x: padding, y: bar.minY + padding, width: textWidth, height: ceil(bounds.height)),
                      options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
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
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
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
