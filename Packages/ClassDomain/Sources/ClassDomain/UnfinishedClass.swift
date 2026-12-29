import Foundation

/// A class the tracker began to follow and never finished, because iOS closed the app before its record was done
/// (decision D40). Having no result is no way out of a miss:
/// - seen there for at least half of it: attended, with the minutes that were seen, none added;
/// - otherwise the ordinary rule: Unsure, which a photo or an answer settles, and Missed after 24 hours.
///
/// Missed at once only when location did watch the whole class. That is `LocationVerdict`, the same rule the tracker uses
/// for the last two days: this is for the older records it leaves behind. When the app is opened makes no difference.
/// A result that can't be read is something else
/// (`LostResults`).
public enum UnfinishedClass {
    /// Weeks that were over when this rule came in stay as they were: "not counted".
    public static let since = CalendarDay(year: 2026, month: 12, day: 28)

    /// How long after class leaving its building still says that I had been there all along. Longer than that, I may
    /// have left and come back while the app was closed for good.
    public static let longestStayAfter: TimeInterval = 60 * 60

    /// iOS tells when I leave a place it watches, also when it had closed the app (it opens it again for that). Until
    /// when I was there after the last sighting, or nil when leaving says nothing about this class.
    ///
    /// - Parameter outsideSince: the first reading outside since that sighting, if there was one: gone by then.
    public static func presentUntil(leaving: Date, lastSeen: Date, outsideSince: Date?, scheduledEnd: Date) -> Date? {
        let until = min(leaving, outsideSince ?? leaving)
        guard until > lastSeen, leaving <= scheduledEnd.addingTimeInterval(longestStayAfter) else { return nil }
        return until
    }

    /// The result such a class gets, or nil: leave its record as it is.
    ///
    /// - Parameters:
    ///   - day: the day in its id, which stays the same wherever the phone goes. A class over midnight belongs to the
    ///     day it starts on.
    ///   - scheduledStart, scheduledEnd: as saved with the record, so a trip to another time zone moves nothing.
    ///   - intervals: when location saw me there. More than one when the app was closed and opened again.
    ///   - partUnwatched: as in `LocationVerdict.status`.
    ///   - isInTimetable: no longer there, it can still count, but nobody asks about it, so it's never a miss.
    ///   - isOff: marked "Not on this week", or in a break.
    public static func result(day: CalendarDay, scheduledStart: Date, scheduledEnd: Date, intervals: [PresenceInterval],
                              coverage: ReadingCoverage?, partUnwatched: Bool, isInTimetable: Bool, isOff: Bool,
                              at now: Date) -> SessionStatus? {
        guard day >= since, !isOff,
              Attendance.photoWindow(scheduledStart: scheduledStart, scheduledEnd: scheduledEnd).end < now else { return nil }
        let minutes = Attendance.minutesPresent(intervals: intervals, scheduledStart: scheduledStart, scheduledEnd: scheduledEnd)
        let scheduled = Int((scheduledEnd.timeIntervalSince(scheduledStart) / 60).rounded())
        let attended = Attendance.isAttended(minutesPresent: minutes, scheduledMinutes: scheduled)
        guard attended || isInTimetable else { return nil }
        return LocationVerdict.status(hasPlace: true, partUnwatched: partUnwatched, checkedInLate: false, leaveUnseen: false,
                                      sawArrival: !intervals.isEmpty, attended: attended,
                                      watchedThrough: coverage?.covers(start: scheduledStart, end: scheduledEnd) ?? false)
    }
}
