import Foundation
import ClassDomain

/// A camera format as the two-camera session sees it: its live picture, and the biggest photo it gives.
/// The size and shape are chosen by `CameraFormat.best`; this settles which of several equal ones.
/// Pure, tested in `LiveFormatTests`.
struct LiveFormat: Equatable {
    var format: CameraFormat
    /// Width × height of its biggest usable photo (`PhotoSize`).
    var photoPixels: Int

    /// The best format at most this wide; nil only for no formats. Of those with the best size, first the ones
    /// that take a big photo: it is what is kept, and one of 3 megapixels loses to one of 12 whatever the live
    /// picture looks like. Then `isSharp`: one that reads every pixel of the sensor, if there is one; otherwise
    /// a binned one (softer, cheaper). Then the biggest photo, and the lowest frame rate (cheapest).
    static func best(in formats: [LiveFormat], maxWidth: Int, isSharp: Bool) -> Int? {
        guard let size = CameraFormat.best(in: formats.map(\.format), maxWidth: maxWidth).map({ formats[$0].format })
        else { return nil }
        let sameSize = formats.indices.filter {
            formats[$0].format.width == size.width && formats[$0].format.height == size.height
        }
        let biggest = sameSize.map { formats[$0].photoPixels }.max() ?? 0
        return sameSize.filter { formats[$0].photoPixels * 2 >= biggest }.max { a, b in
            let x = formats[a], y = formats[b]
            if x.format.isBinned != y.format.isBinned { return x.format.isBinned == isSharp }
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

    /// From good to cheap. Heat only chooses among the first four (`isGoodEnough`).
    static let all: [LiveSetup] = [
        LiveSetup(back: Side(maxWidth: 1920, isSharp: true), front: Side(maxWidth: 1920, isSharp: true)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: true), front: Side(maxWidth: 1920, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: true), front: Side(maxWidth: 1280, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: false), front: Side(maxWidth: 1280, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: true), front: Side(maxWidth: 640, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1920, isSharp: false), front: Side(maxWidth: 640, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 1280, isSharp: false), front: Side(maxWidth: 640, isSharp: false)),
        LiveSetup(back: Side(maxWidth: 640, isSharp: false), front: Side(maxWidth: 640, isSharp: false)),
    ]

    /// Anything less is only for a phone that can't start these.
    var isGoodEnough: Bool { back.maxWidth >= 1920 && front.maxWidth >= 1280 }

    /// The first good enough setup the phone can keep up. If all of those would get it too hot in the end, the
    /// one that asks the least of it (the better one of equals): a photo takes seconds, and iOS pauses a camera
    /// that is too hot. Only when none of them starts, a lesser one. Nil: nothing starts.
    /// `measure` tries one and says what it costs, nil when a camera has no such format.
    static func choose(from setups: [LiveSetup] = all, measure: (LiveSetup) -> Cost?) -> LiveSetup? {
        var coolest: (setup: LiveSetup, pressure: Float)?
        for setup in setups {
            if let coolest, !setup.isGoodEnough { return coolest.setup }
            guard let cost = measure(setup), cost.hardware <= 1 else { continue }
            if cost.pressure <= 1 || !setup.isGoodEnough { return setup }
            if coolest.map({ cost.pressure < $0.pressure }) ?? true { coolest = (setup, cost.pressure) }
        }
        return coolest?.setup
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
