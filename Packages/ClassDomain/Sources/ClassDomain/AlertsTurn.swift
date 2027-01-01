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
        case up
    }

    public private(set) var state: State = .idle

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

    /// Returns whether it comes up now.
    public mutating func comeUp(on screen: ScreenTurn) -> Bool {
        guard state == .waiting, screen.isFreeForTheQuestion else { return false }
        state = .up
        return true
    }

    /// The camera closed it: that's no answer, so it comes again after.
    public mutating func interrupted() {
        if state == .up { state = .waiting }
    }

    /// I answered, or put it away. Returns whether that is news, to remember for good.
    public mutating func answered() -> Bool {
        guard state == .up else { return false }
        state = .idle
        return true
    }

    /// Whether a new badge has to wait for it.
    public var holdsTheScreen: Bool { state != .idle }
}
