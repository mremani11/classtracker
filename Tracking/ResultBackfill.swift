import Foundation
import ClassDomain

/// Glue for `ClassDomain.Backfill`: a result for every past class, with or without location.
///
/// Runs at launch and each time the app comes to the foreground. It walks the timetable from the
/// last run to now and writes an Unsure (`unverified`) `VisitRecord` for every finished class that
/// has no result. `SessionAdapter` then does the rest: an in-class photo counts it (Verified), a note
/// resolves it, and left alone it is Missed 24 h after the class (`SessionSummary.effectiveStatus`).
///
/// - With location on, the tracker reconciles first and keeps its own results; this only fills gaps.
/// - With location off, a record the tracker left `watching` (location turned off mid-class) is
///   finished as Unsure too, keeping the minutes it measured.
/// - When each meeting was first seen is stored, so a class added mid-week creates no past misses.
///
/// New keys only (`backfill.*`); existing records are never deleted.
@MainActor
enum ResultBackfill {
    static let lastRunKey = "backfill.lastRun.v1"
    static let meetingsKey = "backfill.meetingAddedAt.v1"
    /// Longest gap walked (a phone left unopened for over a year only fills the last year).
    static let maxDays = 400

    /// Remembers when meetings first appeared in the timetable (called on every schedule save).
    static func noteMeetings(_ meetingIDs: [String], at now: Date = .now) {
        let known = addedAt()
        let updated = Backfill.recordingNewMeetings(meetingIDs, in: known, at: now)
        if updated.count != known.count { save(updated) }
    }

    /// True when the occurrence started before its meeting was first seen in the timetable (the
    /// tracker's reconcile skips those too). Unknown meetings (before the first run) don't predate it.
    static func predatesTimetable(_ occ: ClassOccurrence) -> Bool {
        guard let added = addedAt()[occ.meeting.id] else { return false }
        return occ.start < added
    }

    /// Fills every gap since the last run. Returns how many classes got a result.
    @discardableResult
    static func run(now: Date = .now, calendar: Calendar = .current) -> Int {
        let locationOn = LocationSetting.isOn
        // The tracker decides first: its results (verified, missed, ...) are never overwritten.
        if locationOn { TrackingEngine.shared.reconcile(now: now) }

        let schedule = TrackingEngine.shared.schedule
        let defaults = AppGroup.defaults
        let added = Backfill.recordingNewMeetings(schedule.meetings.map(\.id), in: addedAt(), at: now)
        save(added)

        let stored = defaults.object(forKey: lastRunKey) as? Double
        let lastRun = stored.map(Date.init(timeIntervalSince1970:))
        defaults.set(max(stored ?? now.timeIntervalSince1970, now.timeIntervalSince1970), forKey: lastRunKey)
        guard let lastRun, lastRun < now else {
            if lastRun == nil { TrackingLog.write("backfill.first_run") }
            return 0
        }

        let records = VisitStore.all()
        let hasResult = Set(records.values.filter { locationOn || $0.status != .watching }.map(\.occurrenceID))
        let due = Backfill.occurrencesNeedingResult(occurrences(schedule, from: lastRun, to: now, calendar: calendar),
                                                    lastRun: lastRun, now: now, addedAt: added, hasResult: hasResult)
        guard !due.isEmpty else { return 0 }

        let results: [VisitRecord] = due.map { occ in
            var rec = records[occ.id] ?? VisitRecord(occurrenceID: occ.id, meetingID: occ.meetingID,
                                                     scheduledStart: occ.scheduledStart, scheduledEnd: occ.scheduledEnd)
            rec.status = .unverified
            return rec
        }
        VisitStore.putAll(results)
        TrackingLog.write("backfill", ["unsure": results.count, "location": locationOn,
                                       "since": lastRun.timeIntervalSince1970])
        return results.count
    }

    /// Every timetable occurrence on the days from `start` to `end`, as the domain sees them.
    static func occurrences(_ schedule: Schedule, from start: Date, to end: Date,
                            calendar: Calendar) -> [TimetableOccurrence] {
        let last = calendar.startOfDay(for: end)
        var first = calendar.startOfDay(for: start)
        if (calendar.dateComponents([.day], from: first, to: last).day ?? 0) >= maxDays,
           let cut = calendar.date(byAdding: .day, value: -(maxDays - 1), to: last) {
            first = cut
        }
        let days = max((calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1, 1)
        return schedule.occurrences(from: first, days: days, calendar: calendar).map {
            TimetableOccurrence(id: $0.id, meetingID: $0.meeting.id, scheduledStart: $0.start, scheduledEnd: $0.end)
        }
    }

    private static func addedAt() -> [String: Date] {
        let raw = AppGroup.defaults.dictionary(forKey: meetingsKey) as? [String: Double] ?? [:]
        return raw.mapValues(Date.init(timeIntervalSince1970:))
    }

    private static func save(_ added: [String: Date]) {
        AppGroup.defaults.set(added.mapValues(\.timeIntervalSince1970), forKey: meetingsKey)
    }
}
