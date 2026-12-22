import Foundation

/// A camera format, reduced to what decides whether to use it when both cameras run at once
/// (stage 5). The phone can only afford so much then, so the size is capped.
public struct CameraFormat: Sendable, Hashable {
    /// The longer side, whichever way the sensor is built in.
    public var width: Int
    public var height: Int
    /// Pixels combined on the sensor: same size, less work.
    public var isBinned: Bool
    public var maxFrameRate: Double

    public init(width: Int, height: Int, isBinned: Bool, maxFrameRate: Double) {
        self.width = max(width, height)
        self.height = min(width, height)
        self.isBinned = isBinned
        self.maxFrameRate = maxFrameRate
    }

    /// Narrower than this is too poor for a photo.
    static let minWidth = 640

    private var isFourByThree: Bool { width * 3 == height * 4 }

    /// The index of the best format at most `maxWidth` wide: 4:3 first (the shape photos are kept
    /// in), then the widest, then the cheapest. If every format is wider, the narrowest one; nil only
    /// for no formats.
    public static func best(in formats: [CameraFormat], maxWidth: Int) -> Int? {
        let fitting = formats.indices.filter { formats[$0].width <= maxWidth && formats[$0].width >= minWidth }
        guard !fitting.isEmpty else {
            let usable = formats.indices.filter { formats[$0].width >= minWidth }
            return (usable.isEmpty ? Array(formats.indices) : usable).min { formats[$0].width < formats[$1].width }
        }
        return fitting.max { a, b in
            let x = formats[a], y = formats[b]
            if x.isFourByThree != y.isFourByThree { return y.isFourByThree }
            if x.width != y.width { return x.width < y.width }
            if x.isBinned != y.isBinned { return y.isBinned }
            return x.maxFrameRate > y.maxFrameRate
        }
    }
}
