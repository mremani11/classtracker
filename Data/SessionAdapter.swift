import Foundation
import ClassDomain

/// Turns the tracker's `VisitRecord`s into the `SessionSummary`s that scoring, Home and sync use.
/// Pure: no clock, no storage.
enum SessionAdapter {
    /// - Skips records still `watching` (not finished yet).
    /// - Status by raw value (the tracker and the domain share them).
    /// - Class label from the meeting (falls back to "Class"); class id = the timetable class, so
    ///   streaks run across edits and across a class's weekdays.
    /// - Minutes from `ClassDomain.Attendance` on the presence intervals (grace windows, no
    ///   double-counted overlaps).
    /// - `isTest` from the meeting, unless `countTestClasses` (then always false).
    /// - Local resolutions applied (note, claimed minutes, photo).
    static func summaries(records: [VisitRecord], schedule: Schedule, memberID: String,
                          resolutions: [String: SessionResolution], countTestClasses: Bool) -> [SessionSummary] {
        let meetings = Dictionary(schedule.meetings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return records.compactMap { rec -> SessionSummary? in
            guard rec.status != .watching, let status = SessionStatus(rawValue: rec.status.rawValue) else { return nil }
            let meeting = meetings[rec.meetingID]
            let minutes = Attendance.minutesPresent(
                intervals: rec.intervals.map { ClassDomain.PresenceInterval(start: $0.start, end: $0.end) },
                openSince: nil, scheduledStart: rec.scheduledStart, scheduledEnd: rec.scheduledEnd)
            let summary = SessionSummary(
                id: rec.occurrenceID, memberID: memberID,
                classID: TimetableConversion.classID(fromMeetingID: rec.meetingID),
                classLabel: meeting?.className ?? "Class",
                scheduledStart: rec.scheduledStart, scheduledEnd: rec.scheduledEnd,
                minutesPresent: minutes, status: status,
                isTest: countTestClasses ? false : (meeting?.isTest ?? false))
            return apply(resolutions[rec.occurrenceID], to: summary)
        }
        .sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
    }

    /// Applies a local resolution: note and photo always; claimed minutes only to an Unverified
    /// session (the only status whose minutes the user may state).
    static func apply(_ resolution: SessionResolution?, to summary: SessionSummary) -> SessionSummary {
        guard let r = resolution else { return summary }
        var s = summary
        if let note = r.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty { s.resolutionNote = note }
        if let photo = r.photoID { s.photoID = photo }
        if s.status == .unverified, let claimed = r.claimedMinutes, s.isResolved {
            s.minutesPresent = max(0, min(claimed, s.scheduledMinutes))
        }
        return s
    }

    /// Full-term badge ranges for my timetable classes.
    static func terms(for schedule: Schedule, calendar: Calendar) -> [TermRange] {
        TimetableConversion.termRanges(for: schedule, calendar: calendar).map {
            TermRange(id: "term-\($0.classID)", name: $0.name, start: $0.start, end: $0.end, classID: $0.classID)
        }
    }
}
