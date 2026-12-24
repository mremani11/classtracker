import XCTest
import UIKit
import ClassDomain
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

    func testFullPipelineCompressesBoth() throws {
        let image = noiseImage(width: 1500, height: 2000)
        let out = try XCTUnwrap(PhotoProcessing.process(image))
        XCTAssertLessThanOrEqual(out.archive.count, PhotoProcessing.archiveTargetBytes)
        XCTAssertLessThanOrEqual(out.share.count, PhotoProcessing.shareTargetBytes)
        let archive = try XCTUnwrap(UIImage(data: out.archive))
        XCTAssertLessThan(archive.size.width, archive.size.height, "portrait stays portrait")
    }

    func testACameraFileComesInUprightAndNoBiggerThanTheArchive() throws {
        // A sensor lies on its side: a 12 megapixel file says how to turn it.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let wide = UIGraphicsImageRenderer(size: CGSize(width: 4032, height: 3024), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4032, height: 3024))
        }
        let sideways = UIImage(cgImage: try XCTUnwrap(wide.cgImage), scale: 1, orientation: .right)
        let kept = try XCTUnwrap(PhotoProcessing.keepable(try XCTUnwrap(sideways.jpegData(compressionQuality: 0.8))))
        XCTAssertEqual(kept.imageOrientation, .up)
        XCTAssertEqual(PhotoProcessing.pixelSize(kept), CGSize(width: 1920, height: 2560))
        XCTAssertNil(PhotoProcessing.keepable(Data([1, 2, 3])))
    }

    func testSmallSimpleImageKeepsSizeAndQuality() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let plain = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        let data = try XCTUnwrap(PhotoProcessing.compress(plain, targetBytes: PhotoProcessing.shareTargetBytes,
                                                          maxDimension: PhotoProcessing.shareMaxDimension))
        let decoded = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(decoded.size.width * decoded.scale, 400, "never upscaled or needlessly shrunk")
    }

    func testSelfieIsSmallAndInTheShapeOfItsCorner() throws {
        // The worst case (noise) from a 16:9 and a 4:3 camera format, both held upright.
        for image in [noiseImage(width: 1080, height: 1920), noiseImage(width: 960, height: 1280)] {
            let data = try XCTUnwrap(PhotoProcessing.selfie(image))
            XCTAssertLessThanOrEqual(data.count, PhotoBudget.targetSelfieBytes)
            let out = try XCTUnwrap(UIImage(data: data))
            XCTAssertEqual(out.size.width / out.size.height, 0.75, accuracy: 0.02)
            XCTAssertLessThanOrEqual(out.size.height * out.scale, PhotoProcessing.selfieMaxDimension)
        }
    }

    func testAMainPhotoAndItsSelfieFitTheBudget() throws {
        let image = noiseImage(width: 1500, height: 2000)
        let main = try XCTUnwrap(PhotoProcessing.process(image))
        XCTAssertNoThrow(try PhotoBudget.check(main: main.share, selfie: PhotoProcessing.selfie(image)))
    }

    func testTheSharedCopyIsNeverTooBigForTheServer() throws {
        XCTAssertLessThan(PhotoProcessing.shareTargetBytes, PhotoBudget.maxMainBytes)
        // Nothing but detail, as big as the camera gives it, upright, lying down and square.
        for (width, height) in [(1920, 2560), (2560, 1920), (2000, 2000)] {
            let share = try XCTUnwrap(PhotoProcessing.process(noiseImage(width: width, height: height))).share
            XCTAssertLessThanOrEqual(share.count, PhotoProcessing.shareTargetBytes, "\(width)x\(height)")
            XCTAssertNoThrow(try PhotoBudget.check(main: share, selfie: nil))
        }
    }

    func testAnOrdinaryPhotoIsSharedAtFullSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let plain = UIGraphicsImageRenderer(size: CGSize(width: 1920, height: 2560), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1920, height: 2560))
        }
        let share = try XCTUnwrap(UIImage(data: try XCTUnwrap(PhotoProcessing.process(plain)).share))
        XCTAssertEqual(PhotoProcessing.pixelSize(share), CGSize(width: 810, height: 1080))
    }

    func testCropKeepsTheMiddle() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Red, green, red stripes: a crop to the middle third is all green.
        let striped = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 100), format: format).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 100))
            UIColor.green.setFill()
            ctx.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        }
        let out = PhotoProcessing.cropped(striped, aspect: 1)
        XCTAssertEqual(PhotoProcessing.pixelSize(out), CGSize(width: 100, height: 100))
        var pixels = [UInt8](repeating: 0, count: 100 * 100 * 4)
        pixels.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            if let cg = out.cgImage { ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 100, height: 100)) }
        }
        for x in [2, 50, 97] {
            let i = 50 * 400 + x * 4
            XCTAssertGreaterThan(pixels[i + 1], 200, "green at \(x)")
            XCTAssertLessThan(pixels[i], 60, "no red at \(x)")
        }
    }
}
