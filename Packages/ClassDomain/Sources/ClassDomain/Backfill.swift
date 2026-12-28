import Foundation

/// One class session in the timetable, as the backfill sees it (the app's `ClassOccurrence`).
public struct TimetableOccurrence: Sendable, Hashable, Identifiable {
    /// The occurrence id (`meetingID:yyyyMMdd`), the same key as the session summary's `id`.
    public var id: String
    /// The weekly meeting it comes from. A new class, or an edited one (new revision), has new ids.
    public var meetingID: String
    public var scheduledStart: Date
    public var scheduledEnd: Date

    public init(id: String, meetingID: String, scheduledStart: Date, scheduledEnd: Date) {
        self.id = id
        self.meetingID = meetingID
        self.scheduledStart = scheduledStart
        self.scheduledEnd = scheduledEnd
    }
}

/// "A result for every past class" (docs/BUILD-PLAN.md, stage 2), with or without location.
///
/// Each time the app opens it walks the timetable from the last time this ran up to now. Every
/// finished occurrence with no result yet gets one: **Unsure** (`SessionStatus.unverified`, 0 minutes).
/// From there the existing rules take over: an in-class photo (or a note) counts it as attended, and
/// left alone it turns Missed 24 h after the class ended (`SessionSummary.effectiveStatus`).
///
/// - The first run (no `lastRun`) starts from now: no retroactive misses after the update.
/// - An occurrence that starts before its meeting was added to the timetable is never filled in, so
///   a class added mid-week creates no past misses.
/// - Occurrences that already have a result are left alone: with location on, the tracker's own
///   results still apply and the backfill only fills the gaps.
public enum Backfill {
    /// When an occurrence is due for a result: when its photo window closes (5 minutes after the
    /// scheduled end). A photo taken at that very moment still settles the Unsure result.
    public static func resultDue(for occurrence: TimetableOccurrence) -> Date {
        Attendance.photoWindow(scheduledStart: occurrence.scheduledStart, scheduledEnd: occurrence.scheduledEnd).end
    }

    /// The occurrences that need an Unsure result at `now`, oldest first.
    ///
    /// - Parameters:
    ///   - lastRun: when this last ran (nil = never: nothing is due, the walk starts now).
    ///   - addedAt: when each meeting was first seen in the timetable (see `recordingNewMeetings`).
    ///     A meeting with no date is treated as not added yet.
    ///   - hasResult: occurrence ids that already have a result.
    ///   - lostUntil: results from before then can't be read (`LostResults`): nothing is made up for them.
    ///   - notOn: occurrence ids marked "Not on this week" (`NotOnThisWeek`): they never get one.
    /// - Returns: every occurrence whose result fell due in `(lastRun, now]`, that started at or
    ///   after its meeting was added, has no result and isn't marked "Not on this week".
    public static func occurrencesNeedingResult(_ occurrences: [TimetableOccurrence], lastRun: Date?, now: Date,
                                                addedAt: [String: Date], hasResult: Set<String>,
                                                notOn: Set<String> = [], lostUntil: Date? = nil) -> [TimetableOccurrence] {
        guard let lastRun, lastRun < now else { return [] }
        return occurrences
            .filter { occ in
                let due = resultDue(for: occ)
                guard due > lastRun, due <= now, !hasResult.contains(occ.id), !notOn.contains(occ.id),
                      !LostResults.isUnknown(scheduledEnd: occ.scheduledEnd, lostUntil: lostUntil),
                      let added = addedAt[occ.meetingID] else { return false }
                return occ.scheduledStart >= added
            }
            .sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
    }

    /// The `lastRun` to walk from. A stored value in the future (the clock was set ahead, then
    /// corrected) counts as `now`: that run fills nothing and the next one walks from `now`, so
    /// no class is skipped until real time catches up and nothing retroactive is created.
    /// The app then stores `now` as the next `lastRun`, never the later of the two.
    public static func effectiveLastRun(stored: Date?, now: Date) -> Date? {
        stored.map { min($0, now) }
    }

    /// The days to list occurrences for: from the day **before** `lastRun`'s day (a class that
    /// starts the evening before can fall due after `lastRun`, past midnight) through `now`'s day,
    /// at most `maxDays` (the most recent ones). Results are deduplicated by `hasResult`.
    public static func daysToWalk(lastRun: Date, now: Date, calendar: Calendar,
                                  maxDays: Int) -> (first: Date, count: Int) {
        let last = calendar.startOfDay(for: now)
        let lastRunDay = calendar.startOfDay(for: min(lastRun, now))
        var first = calendar.date(byAdding: .day, value: -1, to: lastRunDay) ?? lastRunDay
        let span = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        let cap = max(maxDays, 1)
        if span > cap, let cut = calendar.date(byAdding: .day, value: -(cap - 1), to: last) {
            first = cut
        }
        let count = max((calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1, 1)
        return (first, count)
    }

    /// `known` plus every meeting in `meetingIDs` it doesn't have yet, dated `now`. Known meetings
    /// keep their date.
    public static func recordingNewMeetings(_ meetingIDs: [String], in known: [String: Date],
                                            at now: Date) -> [String: Date] {
        var out = known
        for id in meetingIDs where out[id] == nil { out[id] = now }
        return out
    }
}
