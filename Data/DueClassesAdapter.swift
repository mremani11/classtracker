import Foundation
import ClassDomain

/// Counts my timetable for `DueClasses`: what my phone shares with every Crew (decision D41). Pure: no clock, no
/// storage.
extension DueClasses {
    /// - Off ("Not on this week", a break), test and deleted classes aren't in the timetable's occurrences.
    /// - A class that had started before it was in my timetable never gets a result, so it isn't counted.
    /// - A class whose result was due by `lastRun` (`Backfill.resultDue`, a few minutes after its end) counts only if it
    ///   has one: without it the phone knows that nobody can tell (`LostResults`), or its record isn't finished.
    /// - Until then it counts, or nobody would if the app stays closed from now on. Just after midnight that can be a
    ///   class of the day before: then the days start there.
    /// - A class with a result counts, also when it's no longer in the timetable (deleted today, after its photo).
    ///
    /// - Parameters:
    ///   - mine: my summaries, as sent to the Crews.
    ///   - addedAt: when each meeting was added (`ResultBackfill.addedAt`).
    ///   - lastRun: up to when every finished class has got its result (`ResultBackfill.lastRun`).
    static func count(_ schedule: Schedule, mine: [SessionSummary], addedAt: [String: Date], lastRun: Date, countTestClasses: Bool,
                      calendar: Calendar) -> DueClasses {
        let today = calendar.startOfDay(for: lastRun)
        let dayBefore = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let coming = schedule.occurrences(from: dayBefore, days: daysAhead + 1, calendar: calendar).filter { occ in
            let due = Backfill.resultDue(for: TimetableOccurrence(id: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start,
                                                                  scheduledEnd: occ.end))
            return due > lastRun && (countTestClasses || !occ.meeting.isTest) && (addedAt[occ.meeting.id].map { occ.start >= $0 } ?? true)
        }
        let first = coming.map { CalendarDay($0.start, calendar: calendar) }.reduce(CalendarDay(lastRun, calendar: calendar), min)
        var ids: [CalendarDay: Set<String>] = [:]
        for s in mine where !s.isTest && !s.notOnThisWeek {
            let day = CalendarDay(ofClassID: s.id) ?? CalendarDay(s.scheduledStart, calendar: calendar)
            if first <= day { ids[day, default: []].insert(s.id) }
        }
        for occ in coming { ids[CalendarDay(occ.start, calendar: calendar), default: []].insert(occ.id) }
        return DueClasses(from: first, zone: sharedZone(calendar),
                          days: (0..<daysAhead).map { ids[first.adding(days: $0)]?.count ?? 0 })
    }

    /// Whose days these are, as my Crews see it. The only place that decides this: a coarser name that keeps the same
    /// time ("Etc/GMT+5") works too, on friends' phones and in the rules.
    static func sharedZone(_ calendar: Calendar) -> String { calendar.timeZone.identifier }

    /// My timetable is there but can't be read: the app ran, and nobody knows about my classes.
    static func unknown(now: Date, calendar: Calendar) -> DueClasses {
        DueClasses(from: CalendarDay(now, calendar: calendar), zone: sharedZone(calendar), days: [])
    }

    /// What this phone can share now. Nil: it was started before it was first unlocked, so nothing can be read yet.
    @MainActor
    static func ofThisPhone(mine: [SessionSummary], now: Date, calendar: Calendar) -> DueClasses? {
        guard !TrackingEngine.shared.isSavedDataUnread else { return nil }
        guard !TrackingEngine.shared.isScheduleUnreadable else { return .unknown(now: now, calendar: calendar) }
        return count(TrackingEngine.shared.schedule, mine: mine, addedAt: ResultBackfill.addedAt(),
                     lastRun: min(ResultBackfill.lastRun ?? now, now), countTestClasses: DataFlags.countTestClasses, calendar: calendar)
    }
}
