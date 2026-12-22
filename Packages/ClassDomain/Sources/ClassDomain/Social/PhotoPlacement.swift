import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where a photo lands when it fills a view and is cropped around its centre, so a badge dragged on one
/// phone (`BadgePosition`, a fraction of the photo) sits on the same spot of the photo on every other.
public struct PhotoPlacement: Sendable, Equatable {
    /// The whole photo in the view's coordinates; it can stick out on two sides.
    public let frame: CGRect
    let view: CGSize

    /// Photos the camera takes are 3:4; used while a photo's size isn't known.
    public static let cameraSize = CGSize(width: 3, height: 4)

    public init(photo: CGSize?, in view: CGSize) {
        let size = photo.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? Self.cameraSize
        let scale = max(view.width / size.width, view.height / size.height)
        let shown = CGSize(width: size.width * scale, height: size.height * scale)
        self.view = view
        frame = CGRect(x: (view.width - shown.width) / 2, y: (view.height - shown.height) / 2,
                       width: shown.width, height: shown.height)
    }

    /// The badge's centre in the view.
    public func point(_ position: BadgePosition) -> CGPoint {
        CGPoint(x: frame.minX + position.x * frame.width, y: frame.minY + position.y * frame.height)
    }

    public func position(_ point: CGPoint) -> BadgePosition {
        guard frame.width > 0, frame.height > 0 else { return .defaultCorner }
        return BadgePosition(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
    }

    /// `point` moved so that something `size` wide around it stays inside the view, above the lowest
    /// `bottom` points (the buttons there) and below `other` (the selfie) if it would cover it.
    public func keepingInside(_ point: CGPoint, size: Double, bottom: Double = 0, clearOf other: CGRect? = nil) -> CGPoint {
        func clamp(_ v: Double, _ length: Double) -> Double {
            length <= size ? length / 2 : min(max(v, size / 2), length - size / 2)
        }
        let height = max(0, view.height - max(0, bottom))
        var spot = CGPoint(x: clamp(point.x, view.width), y: clamp(point.y, height))
        if let other, CGRect(x: spot.x - size / 2, y: spot.y - size / 2, width: size, height: size).intersects(other) {
            spot.y = clamp(other.maxY + size / 2, height)
        }
        return spot
    }
}
