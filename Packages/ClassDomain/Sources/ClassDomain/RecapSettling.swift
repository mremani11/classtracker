import Foundation

/// When last week's recap may start to wait on Home (`RecapTurn`). The phone first gets what it had saved, maybe Friday's
/// classes, and the server's answers after that, one part at a time. So the recap waits until nothing
/// newer has come in for a few seconds. Without a connection that is also when it shows up. Pure.
public struct RecapSettling: Sendable, Hashable {
    /// Nothing newer for this long: this is all there is.
    public static let quiet: TimeInterval = 4
    /// Never wait longer than this, however much keeps coming in.
    public static let longest: TimeInterval = 12

    private var crewID: String?
    private var version = 0
    private var since = Date.distantPast
    private var lastNews = Date.distantPast
    private var isSettled = false

    public init() {}

    /// The app came back from the background: what it has can be old again.
    public mutating func restart() { crewID = nil }

    /// Seconds until it's worth asking again, or nil: this is all there is.
    /// - Parameter version: another number whenever newer data came in.
    public mutating func wait(crewID: String, version: Int, at now: Date) -> TimeInterval? {
        if self.crewID != crewID {
            self.crewID = crewID
            self.version = version
            since = now
            lastNews = now
            isSettled = false
        } else if self.version != version {
            self.version = version
            lastNews = now
        }
        guard !isSettled else { return nil }
        let left = min(lastNews.addingTimeInterval(Self.quiet), since.addingTimeInterval(Self.longest)).timeIntervalSince(now)
        // Longer than the quiet time can only be a clock that was set back.
        if left > 0, left <= Self.quiet { return left }
        isSettled = true
        return nil
    }
}
