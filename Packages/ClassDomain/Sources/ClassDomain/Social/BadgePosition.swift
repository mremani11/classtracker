import Foundation

/// Where a badge sits on a photo (stage 8, "Drag the badge where you want it"): the badge's centre,
/// as 0…1 of the photo's width and height from its top left corner, so it is right on every phone.
/// Always on the photo, and snapped to thousandths so it survives encoding exactly.
public struct BadgePosition: Codable, Sendable, Hashable {
    public let x: Double
    public let y: Double

    /// Out of range is moved to the edge; a value that isn't a number becomes the default corner's.
    public init(x: Double, y: Double) {
        self.x = Self.snap(x, fallback: Self.cornerX)
        self.y = Self.snap(y, fallback: Self.cornerY)
    }

    /// Top right, where a badge without a position goes.
    public static let defaultCorner = BadgePosition(x: cornerX, y: cornerY)
    private static let cornerX = 0.82
    private static let cornerY = 0.2

    enum CodingKeys: String, CodingKey { case x, y }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(x: try c.decode(Double.self, forKey: .x), y: try c.decode(Double.self, forKey: .y))
    }

    private static func snap(_ v: Double, fallback: Double) -> Double {
        guard v.isFinite else { return fallback }
        return (min(1, max(0, v)) * 1000).rounded() / 1000
    }
}
