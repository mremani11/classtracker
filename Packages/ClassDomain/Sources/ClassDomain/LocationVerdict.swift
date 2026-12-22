import Foundation

/// The result a finished class gets while location is on (the app's `TrackingEngine.reconcile`).
/// Missed is only for a class the phone could have seen from start to end. When it couldn't, the class
/// ends Unsure (`.unverified`) and follows the photo path: a photo or a note counts it, and left alone
/// it is Missed 24 h later.
public enum LocationVerdict {
    /// - Parameters:
    ///   - hasPlace: the class has a place to compare with. Without one it can't be tracked at all.
    ///   - partUnwatched: the class started while it was marked "Not on this week" and the mark was
    ///     undone later, so only the minutes after the undo were measured (`NotOnThisWeek.undoLeavesGap`);
    ///     or it was added to the timetable after it had started.
    ///   - checkedInLate: the old backup reminder was tapped (saved records only).
    ///   - leaveUnseen: arrival seen, leave never seen, and the app stopped hearing from the phone.
    ///   - sawArrival: at least one reading inside the place.
    ///   - attended: the measured minutes meet the half rule.
    ///   - appWasWatching: the app was alive at some point during the class.
    public static func status(hasPlace: Bool, partUnwatched: Bool, checkedInLate: Bool, leaveUnseen: Bool,
                              sawArrival: Bool, attended: Bool, appWasWatching: Bool) -> SessionStatus {
        guard hasPlace else { return .unverified }
        if partUnwatched && !attended { return .unverified }
        if leaveUnseen { return .estimated }
        if checkedInLate { return .lateCheckIn }
        if sawArrival { return attended ? .verified : .missed }
        return appWasWatching ? .missed : .unverified
    }
}
