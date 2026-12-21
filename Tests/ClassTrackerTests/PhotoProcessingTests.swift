import XCTest
import UIKit
@testable import ClassTracker

final class PhotoProcessingTests: XCTestCase {
    /// Random-noise image: the worst case for JPEG, far above both targets at normal quality.
    private func noiseImage(width: Int, height: Int) -> UIImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var generator = SystemRandomNumberGenerator()
        var i = 0
        while i < bytes.count {
            let r = generator.next() as UInt64
            withUnsafeBytes(of: r) { raw in
                for j in 0..<min(8, bytes.count - i) { bytes[i + j] = raw[j] }
            }
            i += 8
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                         space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }

    func testCompressFitsTargets() throws {
        let image = noiseImage(width: 2000, height: 1500)
        XCTAssertGreaterThan(image.jpegData(compressionQuality: 0.9)!.count, PhotoProcessing.archiveTargetBytes,
                             "precondition: the test image needs compressing")

        let archive = try XCTUnwrap(PhotoProcessing.compress(image, targetBytes: PhotoProcessing.archiveTargetBytes,
                                                             maxDimension: PhotoProcessing.archiveMaxDimension))
        XCTAssertLessThanOrEqual(archive.count, PhotoProcessing.archiveTargetBytes)
        let decoded = try XCTUnwrap(UIImage(data: archive))
        XCTAssertLessThanOrEqual(max(decoded.size.width, decoded.size.height) * decoded.scale, PhotoProcessing.archiveMaxDimension)

        let share = try XCTUnwrap(PhotoProcessing.compress(image, targetBytes: PhotoProcessing.shareTargetBytes,
                                                           maxDimension: PhotoProcessing.shareMaxDimension))
        XCTAssertLessThanOrEqual(share.count, PhotoProcessing.shareTargetBytes)
        XCTAssertNotNil(UIImage(data: share))
    }

    func testFullPipelineStampsAndCompressesBoth() throws {
        let image = noiseImage(width: 1500, height: 2000)
        let out = try XCTUnwrap(PhotoProcessing.process(image, className: "Bio 101", takenAt: Date()))
        XCTAssertLessThanOrEqual(out.archive.count, PhotoProcessing.archiveTargetBytes)
        XCTAssertLessThanOrEqual(out.share.count, PhotoProcessing.shareTargetBytes)
        let archive = try XCTUnwrap(UIImage(data: out.archive))
        XCTAssertLessThan(archive.size.width, archive.size.height, "portrait stays portrait")
    }

    func testSmallSimpleImageKeepsSizeAndQuality() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let plain = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        let data = try XCTUnwrap(PhotoProcessing.compress(plain, targetBytes: 60_000, maxDimension: 720))
        let decoded = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(decoded.size.width * decoded.scale, 400, "never upscaled or needlessly shrunk")
    }

    func testStampKeepsPixelSize() {
        let image = noiseImage(width: 640, height: 480)
        let stamped = PhotoProcessing.stamp(image, lines: ["Bio 101", "13 Jan 2026 at 10:23"])
        XCTAssertEqual(PhotoProcessing.pixelSize(stamped), CGSize(width: 640, height: 480))
    }
}
