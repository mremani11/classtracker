import Foundation
import ClassDomain

/// Turns the tracker's `VisitRecord`s into the `SessionSummary`s that scoring, Home and sync use.
/// Pure: no clock, no storage.
enum SessionAdapter {
    /// Whether an occurrence (`"{meeting id}:{day}"`) is a test class's, also when that class is deleted: those have
    /// always had a plain UUID.
    static func isTestClass(occurrenceID: String, schedule: Schedule) -> Bool {
        let id = occurrenceID.lastIndex(of: ":").map { String(occurrenceID[..<$0]) } ?? occurrenceID
        return schedule.meetings.first { $0.id == id }?.isTest ?? (UUID(uuidString: id) != nil)
    }

    /// - Skips records still `watching` (not finished yet), unless a photo already counts the class. `ResultBackfill`
    ///   finishes the ones the tracker never did (`UnfinishedClass`), except from weeks before 28 December 2026: those
    ///   count for nothing, on Me neither (`ResultsState.unfinished`).
    /// - Status by raw value (the tracker and the domain share them).
    /// - Class label from the meeting (falls back to "Class"); class id = the timetable class, so
    ///   streaks run across edits and across a class's weekdays.
    /// - Minutes from `ClassDomain.Attendance` on the presence intervals (grace windows, no
    ///   double-counted overlaps).
    /// - `isTest` from the meeting, unless `countTestClasses` (then always false). A deleted test class has no
    ///   meeting any more: its id still says what it was (`TimetableConversion.isTimetableMeeting`).
    /// - Local resolutions applied (note, photo).
    /// - **In-class photos applied**: the first archive photo taken for the session inside its photo
    ///   window (5 min before start to 5 min after end) becomes its `photoID`, which counts the class
    ///   as attended and earns the Verified seal. It does so **from the moment it's taken**, so my Crews
    ///   hear of it even if this app never runs again after class. With no finished record yet (the class is
    ///   on, the backfill hasn't run since, or the class predates its timetable entry) the summary is
    ///   Unverified with 0 minutes, resolved by the photo. The record that follows has the same id: it
    ///   can add minutes, and never takes the class away. Hours never come from photos.
    ///   Each Crew gets one write when the photo is taken, a second if it's posted there (the photo's id),
    ///   and another only if location then adds something. All of them are the same document.
    /// - **"Not on this week"** (`schedule.notOn`, stage 7): a marked session's summary is flagged
    ///   `notOnThisWeek` (scored like a cancellation, never Missed). A marked session with no result
    ///   gets a flagged summary at once (Unverified, 0 minutes), so my Crews see it, even ahead of
    ///   the class. Nothing else about it changes, so undoing the mark brings back what was there.
    /// - **Something saved can't be read** (`lostUntil`, `LostResults`): classes from before then are left out unless
    ///   there is proof, so nobody hears "missed".
    static func summaries(records: [VisitRecord], schedule: Schedule, memberID: String,
                          resolutions: [String: SessionResolution], countTestClasses: Bool,
                          classPhotos: [PhotoRecord] = [], lostUntil: Date? = nil, now: Date = .now,
                          calendar: Calendar = .current) -> [SessionSummary] {
        func isTest(_ meetingID: String, _ meeting: ClassMeeting?) -> Bool {
            !countTestClasses && (meeting?.isTest ?? !TimetableConversion.isTimetableMeeting(meetingID))
        }
        let meetings = Dictionary(schedule.meetings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let photosBySession = Dictionary(grouping: classPhotos, by: \.occurrenceID)
        func firstClassPhoto(_ id: String, start: Date, end: Date) -> PhotoRecord? {
            (photosBySession[id] ?? [])
                .filter { Attendance.isInPhotoWindow($0.takenAt, scheduledStart: start, scheduledEnd: end) }
                .min { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }
        }
        func withPhoto(_ s: SessionSummary) -> SessionSummary {
            guard s.photoID == nil, let photo = firstClassPhoto(s.id, start: s.scheduledStart, end: s.scheduledEnd)
            else { return s }
            var out = s
            out.photoID = photo.id
            return out
        }

        let recorded = Set(records.map(\.occurrenceID))
        let photoOnly = photosBySession.keys.sorted().compactMap { id -> SessionSummary? in
            guard !recorded.contains(id), let first = photosBySession[id]?.first,
                  let occ = schedule.occurrences(on: first.takenAt, calendar: calendar, includingNotOn: true)
                      .first(where: { $0.id == id }),
                  let photo = firstClassPhoto(id, start: occ.start, end: occ.end) else { return nil }
            let summary = SessionSummary(
                id: id, memberID: memberID, classID: TimetableConversion.classID(fromMeetingID: occ.meeting.id),
                classLabel: occ.meeting.className, scheduledStart: occ.start, scheduledEnd: occ.end,
                minutesPresent: 0, status: .unverified,
                isTest: countTestClasses ? false : occ.meeting.isTest, photoID: photo.id)
            return apply(resolutions[id], to: summary)
        }

        let fromRecords = records.compactMap { rec -> SessionSummary? in
            // Still being watched, but a photo says it: no minutes until the tracker is done, or every reload during
            // class would write again.
            let isPhotoFirst = rec.status == .watching
                && firstClassPhoto(rec.occurrenceID, start: rec.scheduledStart, end: rec.scheduledEnd) != nil
            guard let status = isPhotoFirst ? SessionStatus.unverified : SessionStatus(rawValue: rec.status.rawValue) else { return nil }
            let meeting = meetings[rec.meetingID]
            let minutes = isPhotoFirst ? 0 : rec.minutesPresent
            let summary = SessionSummary(
                id: rec.occurrenceID, memberID: memberID,
                classID: TimetableConversion.classID(fromMeetingID: rec.meetingID),
                classLabel: meeting?.className ?? "Class",
                scheduledStart: rec.scheduledStart, scheduledEnd: rec.scheduledEnd,
                minutesPresent: minutes, status: status, isTest: isTest(rec.meetingID, meeting))
            return withPhoto(apply(resolutions[rec.occurrenceID], to: summary))
        }

        let marks = schedule.notOn ?? NotOnThisWeek()
        let marked = marks.occurrenceIDs
        var out = (fromRecords + photoOnly).map { s -> SessionSummary in
            var s = s
            s.notOnThisWeek = marked.contains(s.id)
            return s
        }
        // A record still `watching` without a photo (marked while the class was on) made no summary above either.
        let made = Set(out.map(\.id))
        out += marks.entries.filter { !made.contains($0.id) }.map { e -> SessionSummary in
            let meeting = meetings[e.meetingID]
            return e.summary(memberID: memberID, classID: TimetableConversion.classID(fromMeetingID: e.meetingID),
                             classLabel: meeting?.className ?? "Class",
                             isTest: isTest(e.meetingID, meeting))
        }
        return LostResults.known(out, lostUntil: lostUntil, at: now)
            .sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
    }

    /// My classes whose result is lost (`LostResults`): over by `lostUntil`, counting, and not in `mine`. Ones the
    /// tracker never finished aren't lost.
    static func lost(mine: Set<String>, records: [VisitRecord], schedule: Schedule, addedAt: [String: Date], memberID: String,
                     lostUntil: Date?, countTestClasses: Bool, calendar: Calendar) -> [SessionSummary] {
        guard let lostUntil else { return [] }
        let known = Dictionary(records.map { ($0.occurrenceID, $0) }, uniquingKeysWith: { a, _ in a })
        var planned: [ClassOccurrence] = []
        // From before it was in my timetable a class has no result to lose.
        if let first = addedAt.values.min(), first < lostUntil {
            let days = (calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: lostUntil).day ?? 0) + 1
            planned = schedule.occurrences(from: first, days: days, calendar: calendar).filter { occ in
                occ.end <= lostUntil && !mine.contains(occ.id) && known[occ.id] == nil
                    && (countTestClasses || !occ.meeting.isTest) && addedAt[occ.meeting.id].map { occ.start >= $0 } == true
            }
        }
        func summary(_ id: String, _ meetingID: String, _ label: String, _ start: Date, _ end: Date) -> SessionSummary {
            SessionSummary(id: id, memberID: memberID, classID: TimetableConversion.classID(fromMeetingID: meetingID), classLabel: label,
                           scheduledStart: start, scheduledEnd: end, minutesPresent: 0, status: .unverified)
        }
        // Left out by `LostResults.known`: there is a record, and nothing that proves it.
        let unproven = records.filter { r in
            r.status != .watching && r.scheduledEnd <= lostUntil && !mine.contains(r.occurrenceID)
                && (countTestClasses || TimetableConversion.isTimetableMeeting(r.meetingID))
        }
        let labels = Dictionary(schedule.meetings.map { ($0.id, $0.className) }, uniquingKeysWith: { a, _ in a })
        return planned.map { summary($0.id, $0.meeting.id, $0.meeting.className, $0.start, $0.end) }
            + unproven.map { summary($0.occurrenceID, $0.meetingID, labels[$0.meetingID] ?? "Class", $0.scheduledStart, $0.scheduledEnd) }
    }

    /// Applies a local resolution: note and photo. Minutes are never touched: a resolved
    /// Unverified session counts as attended (see `SessionSummary.scoringState`) and its minutes
    /// stay what the tracker measured, so hours only ever come from location. A legacy
    /// `claimedMinutes` is ignored.
    static func apply(_ resolution: SessionResolution?, to summary: SessionSummary) -> SessionSummary {
        guard let r = resolution else { return summary }
        var s = summary
        if let note = r.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty { s.resolutionNote = note }
        if let photo = r.photoID { s.photoID = photo }
        return s
    }

    /// Full-term badge ranges for my timetable classes.
    static func terms(for schedule: Schedule, calendar: Calendar) -> [TermRange] {
        TimetableConversion.termRanges(for: schedule, calendar: calendar).map {
            TermRange(id: "term-\($0.classID)", name: $0.name, start: $0.start, end: $0.end, classID: $0.classID)
        }
    }
}
