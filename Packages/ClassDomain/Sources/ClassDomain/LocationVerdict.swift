import Foundation

/// When location was read during a class: whether the phone could really have seen it from start to end.
/// Only times, never where.
public struct ReadingCoverage: Codable, Sendable, Hashable {
    /// The tracker asks for a reading every 5 minutes, so two may fail.
    public static let longestAllowedGap: TimeInterval = 15 * 60

    public private(set) var last: Date?
    /// The longest time without a reading since the class started, up to `last`.
    public private(set) var longestGap: TimeInterval = 0

    public init() {}

    public mutating func add(_ time: Date, classStart: Date) {
        guard last.map({ time > $0 }) ?? true else { return }
        if time > classStart { longestGap = max(longestGap, time.timeIntervalSince(max(last ?? classStart, classStart))) }
        last = time
    }

    /// Never without a reading during the class itself.
    public func covers(start: Date, end: Date) -> Bool {
        guard let last, last >= start else { return false }
        return max(longestGap, end.timeIntervalSince(last)) <= Self.longestAllowedGap
    }
}

/// The result a finished class gets while location is on (the app's `TrackingEngine.reconcile`).
/// Only what was seen counts: nobody is taken as there until the end because the app stopped (decision D40).
/// Missed is only for a class the phone really watched from start to end, whatever else it saw: somebody seen
/// leaving may have come back. When it didn't, the class ends Unsure (`.unverified`) and follows the photo path:
/// a photo or a note counts it, and left alone it is Missed 24 h later.
public enum LocationVerdict {
    /// What one reading says about being at a place.
    public enum Sighting: Sendable, Hashable { case inside, outside, unclear }

    /// How far outside the place a reading may be and still count as there.
    static let largestAllowance = 100.0

    /// Outside only when the whole circle the reading may be off by is: one that still touches the place is no
    /// proof of having been away. All in metres.
    public static func sighting(distance: Double, radius: Double, accuracy: Double) -> Sighting {
        if distance <= radius + min(accuracy, largestAllowance) { return .inside }
        return distance <= radius + accuracy ? .unclear : .outside
    }

    /// - Parameters:
    ///   - hasPlace: the class has a place to compare with. Without one it can't be tracked at all.
    ///   - partUnwatched: the class started while it was marked "Not on this week" and the mark was
    ///     undone later, so only the minutes after the undo were measured (`NotOnThisWeek.undoLeavesGap`);
    ///     or it was added to the timetable after it had started.
    ///   - checkedInLate: the old backup reminder was tapped (saved records only).
    ///   - leaveUnseen: arrival seen, leave never seen, and the app stopped hearing from the phone. Only for classes
    ///     from before `UnfinishedClass.since`, which were then taken as attended until the end.
    ///   - sawArrival: at least one reading inside the place.
    ///   - attended: the measured minutes meet the half rule.
    ///   - watchedThrough: readings came in during the whole class (`ReadingCoverage.covers`). An app that
    ///     was awake but got none has seen nothing.
    public static func status(hasPlace: Bool, partUnwatched: Bool, checkedInLate: Bool, leaveUnseen: Bool,
                              sawArrival: Bool, attended: Bool, watchedThrough: Bool) -> SessionStatus {
        guard hasPlace || attended else { return .unverified }   // its place can be gone since I was seen there
        if partUnwatched && !attended { return .unverified }
        if leaveUnseen { return .estimated }
        if checkedInLate { return .lateCheckIn }
        if sawArrival && attended { return .verified }
        return watchedThrough ? .missed : .unverified
    }
}
