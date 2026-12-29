import Foundation
import ClassDomain

/// Up to when something is lost that says how a class went (`ClassDomain.LostResults`).
@MainActor
enum LostData {
    /// Results, answers, photos and the marks in the timetable: for whatever reads a class without a result.
    static func until(now: Date = .now) -> Date? {
        if TrackingEngine.shared.isSavedDataUnread { return now }
        let defaults = AppGroup.defaults
        return [results(now: now), PhotoStore.shared.listLostUntil(now: now),
                SavedJSON.lostUntil([String: SessionResolution].self, key: ResolutionStore.savedKey, in: defaults, now: now),
                SavedJSON.lostUntil(Schedule.self, key: "schedule.v1", in: defaults, now: now)].compactMap { $0 }.max()
    }

    /// Only the results themselves: for whatever makes new ones. They must still be made while the photos can't be
    /// read yet, or those classes would never get one.
    static func results(now: Date = .now) -> Date? {
        SavedJSON.lostUntil([String: VisitRecord].self, key: VisitStore.visitsKey, in: AppGroup.defaults, now: now)
    }
}

/// Glue for `ClassDomain.Backfill`: a result for every past class, with or without location.
///
/// Runs at launch and each time the app comes to the foreground. It walks the timetable from the
/// last run to now and writes an Unsure (`unverified`) `VisitRecord` for every finished class that
/// has no result. `SessionAdapter` then does the rest: an in-class photo counts it (Verified), a note
/// resolves it, and left alone it is Missed 24 h after the class (`SessionSummary.effectiveStatus`).
///
/// - With location on, the tracker reconciles first and keeps its own results; this only fills gaps.
/// - A record the tracker left `watching` (iOS closed the app, or location was turned off mid-class) is
///   finished by what was seen, whatever its age (`finishRecords`).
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
        predatesTimetable(meetingID: occ.meeting.id, start: occ.start)
    }

    static func predatesTimetable(meetingID: String, start: Date) -> Bool {
        guard let added = addedAt()[meetingID] else { return false }
        return start < added
    }

    /// The classes among these that started before they were in the timetable: they never get a result.
    static func predating(_ classes: [PlannedClass]) -> Set<String> {
        let added = addedAt()
        return Set(classes.filter { c in
            // The id is `meetingID:yyyyMMdd` (`ClassOccurrence.id`).
            guard let colon = c.id.lastIndex(of: ":"), let since = added[String(c.id[..<colon])] else { return false }
            return c.scheduledStart < since
        }.map(\.id))
    }

    /// Fills every gap since the last run. Returns how many classes got a result.
    @discardableResult
    static func run(now: Date = .now, calendar: Calendar = .current) -> Int {
        // It only looks empty: walking it now would skip these days for good.
        guard !TrackingEngine.shared.isScheduleUnreadable else { return 0 }
        let locationOn = LocationSetting.isOn
        // The tracker decides first: its results (verified, missed, ...) are never overwritten.
        if locationOn { TrackingEngine.shared.reconcile(now: now) }

        let schedule = TrackingEngine.shared.schedule
        // Before `lastRun` moves on: that says every class until then has its result.
        let finished = finishRecords(schedule, now: now, calendar: calendar)
        let defaults = AppGroup.defaults
        let added = Backfill.recordingNewMeetings(schedule.meetings.map(\.id), in: addedAt(), at: now)
        save(added)

        // A stored lastRun in the future (clock set ahead, then corrected) counts as now, and the
        // next lastRun is always now, so the walk resumes from real time.
        let stored = (defaults.object(forKey: lastRunKey) as? Double).map(Date.init(timeIntervalSince1970:))
        let lastRun = Backfill.effectiveLastRun(stored: stored, now: now)
        defaults.set(now.timeIntervalSince1970, forKey: lastRunKey)
        if let stored, stored > now { TrackingLog.write("backfill.clock_corrected", ["stored": stored.timeIntervalSince1970]) }
        guard let lastRun, lastRun < now else {
            if lastRun == nil { TrackingLog.write("backfill.first_run") }
            return finished
        }

        let records = VisitStore.all()
        let hasResult = Set(records.values.filter { Self.hasResult($0, locationOn: locationOn) }.map(\.occurrenceID))
        let due = Backfill.occurrencesNeedingResult(occurrences(schedule, from: lastRun, to: now, calendar: calendar),
                                                    lastRun: lastRun, now: now, addedAt: added, hasResult: hasResult,
                                                    notOn: schedule.notOnIDs, lostUntil: LostData.results(now: now))
        guard !due.isEmpty else { return finished }

        let results: [VisitRecord] = due.map { occ in
            var rec = records[occ.id] ?? VisitRecord(occurrenceID: occ.id, meetingID: occ.meetingID,
                                                     scheduledStart: occ.scheduledStart, scheduledEnd: occ.scheduledEnd)
            rec.status = .unverified
            return rec
        }
        VisitStore.putAll(results)
        TrackingLog.write("backfill", ["unsure": results.count, "location": locationOn,
                                       "since": lastRun.timeIntervalSince1970])
        BackgroundResults.made()
        return finished + results.count
    }

    /// Records still `watching` after their class, which the tracker didn't get to (`UnfinishedClass`). It looks at
    /// all of them, not only at those since the last run, and each gets its result once. Returns how many did.
    private static func finishRecords(_ schedule: Schedule, now: Date, calendar: Calendar) -> Int {
        let off = schedule.notOnIDs
        let finished = VisitStore.all().values.compactMap { record -> VisitRecord? in
            guard record.status == .watching, let day = ClassOccurrence.calendarDay(ofID: record.occurrenceID),
                  let result = UnfinishedClass.result(
                      day: day, scheduledStart: record.scheduledStart, scheduledEnd: record.scheduledEnd,
                      intervals: record.intervals.map { ClassDomain.PresenceInterval(start: $0.start, end: $0.end) },
                      coverage: record.coverage, partUnwatched: record.partUnwatched == true,
                      isInTimetable: schedule.occurrence(id: record.occurrenceID, calendar: calendar) != nil,
                      isOff: off.contains(record.occurrenceID), at: now) else { return nil }
            var record = record
            record.status = VisitRecord.Status(rawValue: result.rawValue) ?? .unverified   // same raw values
            return record
        }
        guard !finished.isEmpty else { return 0 }
        VisitStore.putAll(finished)
        BackgroundResults.made()   // here: `run` can stop early when these were all
        TrackingLog.write("backfill.unfinished", ["attended": finished.filter { $0.status == .verified }.count, "of": finished.count])
        return finished.count
    }

    /// I just answered for a class: it needs a result for the note to count, also when its own was lost. (`run`
    /// makes none for those, so that nothing is said about them unasked.)
    static func makeResult(forAnswered id: String, start: Date, end: Date) {
        guard let colon = id.lastIndex(of: ":") else { return }
        var record = VisitStore.get(id) ?? VisitRecord(occurrenceID: id, meetingID: String(id[..<colon]), scheduledStart: start, scheduledEnd: end)
        // With location on, a record the tracker has begun is its to finish.
        guard VisitStore.get(id) == nil || !hasResult(record, locationOn: LocationSetting.isOn) else { return }
        record.status = .unverified
        VisitStore.put(record)
    }

    /// With location on, a record still `watching` is the tracker's to finish, except one whose class was
    /// put back on after it started: if the tracker didn't get to it (it looks back two days), Unsure is
    /// all it can be.
    static func hasResult(_ record: VisitRecord, locationOn: Bool) -> Bool {
        record.status != .watching || (locationOn && record.partUnwatched != true)
    }

    /// Every timetable occurrence on the days the walk covers (`Backfill.daysToWalk`: from the day
    /// before `start` through `end`'s day), as the domain sees them.
    static func occurrences(_ schedule: Schedule, from start: Date, to end: Date,
                            calendar: Calendar) -> [TimetableOccurrence] {
        let walk = Backfill.daysToWalk(lastRun: start, now: end, calendar: calendar, maxDays: maxDays)
        return schedule.occurrences(from: walk.first, days: walk.count, calendar: calendar).map {
            TimetableOccurrence(id: $0.id, meetingID: $0.meeting.id, scheduledStart: $0.start, scheduledEnd: $0.end)
        }
    }

    /// Up to when every finished class has got its result. Nil: it never ran.
    static var lastRun: Date? {
        (AppGroup.defaults.object(forKey: lastRunKey) as? Double).map(Date.init(timeIntervalSince1970:))
    }

    static func addedAt() -> [String: Date] {
        let raw = AppGroup.defaults.dictionary(forKey: meetingsKey) as? [String: Double] ?? [:]
        return raw.mapValues(Date.init(timeIntervalSince1970:))
    }

    private static func save(_ added: [String: Date]) {
        AppGroup.defaults.set(added.mapValues(\.timeIntervalSince1970), forKey: meetingsKey)
    }
}
