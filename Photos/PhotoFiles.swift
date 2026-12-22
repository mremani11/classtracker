import UIKit
import ImageIO

/// Reads and decodes photos away from the main thread, so scrolling never waits for a JPEG.
enum PhotoFiles {
    /// - Parameter maxPixels: the longest side needed; nil: full size.
    static func image(at url: URL, maxPixels: Int? = nil) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let maxPixels else { return (try? Data(contentsOf: url)).flatMap(UIImage.init(data:))?.preparingForDisplay() }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceShouldCacheImmediately: true,
                                            kCGImageSourceThumbnailMaxPixelSize: maxPixels]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: small)
        }.value
    }

    static func decoded(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { UIImage(data: data)?.preparingForDisplay() }.value
    }
}
