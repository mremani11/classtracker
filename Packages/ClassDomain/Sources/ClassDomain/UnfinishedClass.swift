import Foundation

/// A class the tracker began to follow and never finished, because iOS closed the app before its record was done
/// (decision D40). Having no result is no way out of a miss:
/// - seen there for at least half of it: attended, with the minutes that were seen, none added;
/// - otherwise the ordinary rule: Unsure, which a photo or an answer settles, and Missed after 24 hours.
///
/// Missed at once only when location did watch the whole class (`LocationVerdict`). The tracker itself goes first:
/// this is for what it leaves behind (it looks back two days). A result that can't be read is something else
/// (`LostResults`).
public enum UnfinishedClass {
    /// Weeks that were over when this rule came in stay as they were: "not counted".
    public static let since = CalendarDay(year: 2026, month: 12, day: 28)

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
