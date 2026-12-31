import UIKit
import ImageIO

/// Reads and decodes photos away from the main thread, so scrolling never waits for a JPEG.
enum PhotoFiles {
    /// - Parameter maxPixels: the longest side needed; nil: full size.
    static func image(at url: URL, maxPixels: Int? = nil) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let maxPixels else { return (try? Data(contentsOf: url)).flatMap(UIImage.init(data:))?.preparingForDisplay() }
            return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { image($0, maxPixels: maxPixels) }
        }.value
    }

    /// A Crew's photo or selfie, no larger than the app sends them.
    static func decoded(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { image(data, maxPixels: Int(PhotoProcessing.shareMaxDimension)) }.value
    }

    /// Decoded straight to at most `maxPixels` on its longest side, upright.
    static func image(_ data: Data, maxPixels: Int) -> UIImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { image($0, maxPixels: maxPixels) }
    }

    private static func image(_ source: CGImageSource, maxPixels: Int) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}
