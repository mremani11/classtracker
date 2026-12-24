import Foundation
import ClassDomain

/// A camera format as the two-camera session sees it: its live picture, and the biggest photo it gives.
/// The size and shape are chosen by `CameraFormat.best`; this settles which of several equal ones.
/// Pure, tested in `LiveFormatTests`.
struct LiveFormat: Equatable {
    var format: CameraFormat
    /// Width × height of its biggest usable photo (`PhotoSize`).
    var photoPixels: Int

    /// The best format at most this wide. `isSharp`: only one that reads every pixel of the sensor; nil when
    /// the best size has none. Otherwise a binned one (softer, cheaper) is preferred. Among equals: the
    /// biggest photo, then the lowest frame rate (cheapest).
    static func best(in formats: [LiveFormat], maxWidth: Int, isSharp: Bool) -> Int? {
        guard let size = CameraFormat.best(in: formats.map(\.format), maxWidth: maxWidth).map({ formats[$0].format })
        else { return nil }
        let isBinned = isSharp ? false : size.isBinned
        return formats.indices.filter {
            let f = formats[$0].format
            return f.width == size.width && f.height == size.height && f.isBinned == isBinned
        }.max { a, b in
            let x = formats[a], y = formats[b]
            if x.photoPixels != y.photoPixels { return x.photoPixels < y.photoPixels }
            return x.format.maxFrameRate > y.format.maxFrameRate
        }
    }
}

/// One way to run both cameras: how wide each live picture may be, and whether it has to be a sharp one.
struct LiveSetup: Equatable {
    struct Side: Equatable {
        var maxWidth: Int
        var isSharp: Bool
    }

    var back: Side
    var front: Side

    /// What a setup asks of the phone. Above 1, `hardware` means it won't start at all; `pressure` that it
    /// works, but not for long before the phone is too hot.
    struct Cost: Equatable {
        var hardware: Float
        var pressure: Float
    }

    /// From good to cheap. The back camera, which takes the class photo, keeps its quality longest.
    static let all: [LiveSetup] = [
        LiveSetup(back: Side(maxWidth: 1920, isSharp: true), front: Side(maxWidth: 1920, isSharp: true)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: true), front: Side(maxWidth: 1920, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: true), front: Side(maxWidth: 1280, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: true), front: Side(maxWidth: 640, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: false), front: Side(maxWidth: 1280, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: false), front: Side(maxWidth: 640, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1280, isSharp: false), front: Side(maxWidth: 640, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 640, isSharp: false), front: Side(maxWidth: 640, isSharp: false)),
    ]

    /// The first setup the phone can keep up; else the first that starts at all; nil: none does.
    /// `measure` tries one and says what it costs, nil when a camera doesn't have it.
    static func choose(from setups: [LiveSetup] = all, measure: (LiveSetup) -> Cost?) -> LiveSetup? {
        var starts: LiveSetup?
        for setup in setups {
            guard let cost = measure(setup), cost.hardware <= 1 else { continue }
            if cost.pressure <= 1 { return setup }
            starts = starts ?? setup
        }
        return starts
    }
}

/// How big a photo to ask a format for. iOS takes the smallest it has unless told otherwise.
enum PhotoSize {
    /// 12 megapixels and a bit. The 48 megapixel ones take long and a lot of memory, and nothing here shows them.
    static let main = 14_000_000
    /// For the small picture in the corner, when both are taken at once.
    static let corner = 3_000_000

    /// The index of the biggest size within the limit; if all are bigger, the smallest. Nil only for no sizes.
    static func best(in pixels: [Int], limit: Int) -> Int? {
        pixels.indices.filter { pixels[$0] <= limit }.max { pixels[$0] < pixels[$1] }
            ?? pixels.indices.min { pixels[$0] < pixels[$1] }
    }
}
