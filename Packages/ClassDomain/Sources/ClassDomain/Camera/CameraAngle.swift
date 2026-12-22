import Foundation

/// How far to turn a camera's picture so it is upright (stage 5). The angle always comes from the phone
/// (`AVCaptureDevice.RotationCoordinator`), because it depends on how that camera is built in: held
/// upright, most need 90 degrees and the front camera of the iPhone 17 and Air needs 0.
public enum CameraAngle {
    /// The live picture's angle, or nil when it isn't known. The phone works it out from where the
    /// picture is on the screen and answers 0 while it isn't there, which says nothing.
    public static func preview(reported: Double, isOnScreen: Bool) -> Double? { isOnScreen ? reported : nil }

    /// What to set on a connection that is at `current`; nil = leave it alone (not known, already
    /// right, or not possible, which would throw an exception).
    public static func change(to wanted: Double?, from current: Double, isSupported: (Double) -> Bool) -> Double? {
        guard let wanted, wanted != current, isSupported(wanted) else { return nil }
        return wanted
    }

    /// Whether every camera that is on has its angle. Until then a photo could come out lying on its side,
    /// so the camera isn't ready: right after switching to another one, its angle is still on its way.
    public static func areKnown<Side: Hashable>(_ angles: [Side: Double], for on: some Sequence<Side>) -> Bool {
        on.allSatisfy { angles[$0] != nil }
    }
}
