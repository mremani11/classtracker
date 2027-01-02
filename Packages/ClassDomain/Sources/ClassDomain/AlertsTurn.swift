import Foundation

/// When the question about class alerts comes: once, after a photo was sent, and only if iOS would still ask.
/// It waits until the camera and everything else is gone, and a new badge waits for it. Pure.
public struct AlertsTurn: Sendable, Hashable {
    public enum State: Sendable, Hashable {
        case idle
        /// A photo was sent; iOS hasn't said yet whether it can still ask.
        case checking
        /// It comes up as soon as nothing else is on screen.
        case waiting
        /// It was asked for. Whether it really is on screen: `isSeen`.
        case up
    }

    public private(set) var state: State = .idle
    /// It's really on screen. If something else opens in the same moment it may never get there.
    public private(set) var isSeen = false

    public init() {}

    /// A photo got to a Crew. Returns whether iOS has to be asked if it can still ask; then call `checked`.
    /// - Parameter wasAsked: I answered this question before, on this phone.
    public mutating func photoSent(wasAsked: Bool) -> Bool {
        guard state == .idle, !wasAsked else { return false }
        state = .checking
        return true
    }

    /// - Parameter canAsk: false when iOS has an answer already, yes or no.
    public mutating func checked(canAsk: Bool) {
        guard state == .checking else { return }
        state = canAsk ? .waiting : .idle
    }

    /// Returns whether it comes up now. One that was asked for but isn't there, with nothing else on screen, waits
    /// again and comes the next time.
    public mutating func comeUp(on screen: ScreenTurn) -> Bool {
        guard needsALook, screen.isFreeForTheQuestion else { return false }
        guard state == .waiting else {
            interrupted()
            return false
        }
        state = .up
        return true
    }

    /// It's on screen.
    public mutating func cameUp() {
        if state == .up { isSeen = true }
    }

    /// The camera closed it: that's no answer, so it comes again after.
    public mutating func interrupted() {
        guard state == .up else { return }
        state = .waiting
        isSeen = false
    }

    /// I answered, or put it away. Returns whether that is news, to remember for good. One I never saw has no answer.
    public mutating func answered() -> Bool {
        guard state == .up, isSeen else {
            interrupted()
            return false
        }
        state = .idle
        isSeen = false
        return true
    }

    /// It waits for its turn, or was asked for and isn't there yet.
    public var needsALook: Bool { state == .waiting || (state == .up && !isSeen) }

    /// From waiting until it's answered. All that time something may still put it back to waiting.
    public var isOpenQuestion: Bool { state == .waiting || state == .up }

    /// Whether a new badge has to wait for it.
    public var holdsTheScreen: Bool { state != .idle }
}
