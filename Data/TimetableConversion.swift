import Foundation
import CoreLocation
import ClassDomain

/// One class in the user's timetable, as a plain value (the SwiftData `TimetableClass` mirrors it).
///
/// A class meets on one or more weekdays, in one place, during one term: at one time, but for the weekdays
/// in `dayTimes`.
/// It becomes one `ClassMeeting` per weekday. "Edits apply from the next session that hasn't
/// started": when a class that already had sessions is edited, its old meetings are kept in
/// `retired`, and new meetings (a new `revision`, so new meeting ids) start on the cutover day:
/// today, or tomorrow if today's session of the class has already started (see `cutoverDay`).
///
/// A change can also start later ("from 18 January at 10:00", `applyEdit(startingOn:)`). Then the entry already
/// has the new times with `effectiveFrom` on that day, and the meetings in `retired` go on until the day before:
/// one class with one id, so its streak, room, marks and photos stay with it (`periods`).
struct TimetableEntry: Equatable {
    var id: String
    var name: String
    /// A `WatchedPlace` id, or `ClassMeeting.noPlaceID` (the default) for a class without a place.
    var placeID: String = ClassMeeting.noPlaceID
    /// Calendar weekdays, 1 = Sunday ... 7 = Saturday.
    var weekdays: [Int]
    /// The time on the clock, in minutes (`ClassMeeting`).
    var startMinute: Int
    var endMinute: Int
    var termStart: Date
    /// Last day of the term (any time on that day).
    var termEnd: Date
    /// Bumped each time an edit retires the current meetings.
    var revision: Int = 0
    /// First day the current revision applies (nil = from the term start).
    var effectiveFrom: Date?
    /// Meetings of earlier revisions, kept so past sessions keep their class and place. While a change is
    /// still to come, also those that go on until then.
    var retired: [ClassMeeting] = []
    /// Set when the class was deleted: no current meetings any more, history stays.
    var archivedAt: Date?
    /// Which weeks it meets (stage 7): weekly (default, and every class saved before), every two
    /// weeks from an anchor week, or exact dates (then the dates' weekdays replace `weekdays`).
    var recurrence: MeetingRecurrence = .weekly
    /// Weekdays with another time or room than the rest. Empty for most classes.
    var dayTimes: [Int: DayTime] = [:]

    var times: WeekTimes { WeekTimes(startMinute: startMinute, endMinute: endMinute, days: dayTimes) }
    var isArchived: Bool { archivedAt != nil }
    var hasPlace: Bool { placeID != ClassMeeting.noPlaceID }
}

/// Pure conversion between the timetable (SwiftData) and the tracker's `Schedule`.
enum TimetableConversion {
    /// A pin this close to an existing building reuses it (one building = one region).
    static let placeReuseDistance: CLLocationDistance = 30
    static let defaultBuildingRadius: Double = 150
    static let defaultCampusRadius: Double = 600
    static let defaultHomeRadius: Double = 200

    // MARK: Meeting ids

    /// `<classID>#r<revision>#d<weekday>`: stable per class, revision and weekday.
    static func meetingID(classID: String, revision: Int, weekday: Int) -> String {
        "\(classID)#r\(revision)#d\(weekday)"
    }

    /// The timetable class a meeting belongs to. Test classes (plain UUID ids) map to themselves.
    static func classID(fromMeetingID id: String) -> String {
        guard let hash = id.firstIndex(of: "#") else { return id }
        return String(id[..<hash])
    }

    /// A meeting of the timetable, by its id, also when the class is gone. Anything else is a test class: those
    /// have always had a plain UUID.
    static func isTimetableMeeting(_ id: String) -> Bool { id.contains("#") }

    // MARK: Entry -> meetings

    /// The meetings of the current revision (none when archived), carrying the entry's recurrence
    /// (nil for weekly, so weekly classes are stored exactly as before). For exact dates there is
    /// one meeting per weekday the dates fall on; the term still bounds them.
    static func currentMeetings(_ entry: TimetableEntry, calendar: Calendar) -> [ClassMeeting] {
        guard !entry.isArchived else { return [] }
        var start = calendar.startOfDay(for: entry.termStart)
        // As it was saved: the middle of the day for a change that starts later (`noon`).
        if let from = entry.effectiveFrom, from > start { start = from }
        let end = calendar.startOfDay(for: entry.termEnd)
        let weekdays = entry.recurrence.dateWeekdays(calendar: calendar) ?? Set(entry.weekdays)
        let recurrence: MeetingRecurrence? = entry.recurrence == .weekly ? nil : entry.recurrence
        return weekdays.sorted().map { weekday in
            ClassMeeting(id: meetingID(classID: entry.id, revision: entry.revision, weekday: weekday),
                         className: entry.name, placeID: entry.placeID, weekday: weekday,
                         startMinute: entry.times.start(on: weekday) ?? entry.startMinute,
                         endMinute: entry.times.end(on: weekday) ?? entry.endMinute,
                         termStart: start, termEnd: end, isTest: false, recurrence: recurrence)
        }
    }

    /// The days of a class that have a time of their own, from the meetings the tracker has: for when what the
    /// timetable itself has about them can't be read. Without rooms, which the tracker doesn't know.
    static func dayTimes(of entry: TimetableEntry, in schedule: Schedule) -> [Int: DayTime] {
        var out: [Int: DayTime] = [:]
        for m in schedule.meetings where !m.isTest && m.id == meetingID(classID: entry.id, revision: entry.revision, weekday: m.weekday) {
            if m.startMinute != entry.startMinute || m.endMinute != entry.endMinute {
                out[m.weekday] = DayTime(startMinute: m.startMinute, endMinute: m.endMinute)
            }
        }
        return out
    }

    /// The classes `dayTimes(of:in:)` can't speak for: the tracker doesn't have all of their meetings under these
    /// ids (the class was changed, and the tracker never got it). They may have had a day with its own time.
    static func unknownTimes(_ entries: [TimetableEntry], in schedule: Schedule, calendar: Calendar) -> [TimetableEntry] {
        let known = Set(schedule.meetings.map(\.id))
        return entries.filter { currentMeetings($0, calendar: calendar).contains { !known.contains($0.id) } }
    }

    /// A class's meetings of other revisions than the current one, from those the tracker has. `revision` nil: the
    /// class was deleted, so all of them.
    static func retired(of id: String, revision: Int?, in schedule: Schedule) -> [ClassMeeting] {
        schedule.meetings.filter { m in
            !m.isTest && classID(fromMeetingID: m.id) == id && m.id != revision.map { meetingID(classID: id, revision: $0, weekday: m.weekday) }
        }
    }

    /// Retired plus current meetings.
    static func allMeetings(_ entry: TimetableEntry, calendar: Calendar) -> [ClassMeeting] {
        entry.retired + currentMeetings(entry, calendar: calendar)
    }

    /// True when the class already had (or could have had) a session before `today`.
    static func hasPast(_ entry: TimetableEntry, today: Date, calendar: Calendar) -> Bool {
        let firstDay = calendar.startOfDay(for: max(entry.termStart, entry.effectiveFrom ?? entry.termStart))
        return firstDay < calendar.startOfDay(for: today)
    }

    /// Presence this long before the start already belongs to a session (the 10-minute grace).
    static let sessionStartGrace: TimeInterval = 10 * 60

    /// The first day an edit made at `now` can apply from without touching a session that has
    /// already started: tomorrow if any occurrence of the class's current meetings today has
    /// started (now ≥ its start minus the 10-minute grace), otherwise today. Today's started (or
    /// finished) session then keeps its old meeting, so its visit record keeps its class and place.
    /// The same for meetings that go on until a later change.
    static func cutoverDay(_ entry: TimetableEntry, now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        let todays = Schedule(places: [], meetings: allMeetings(entry, calendar: calendar))
            .occurrences(on: today, calendar: calendar)
        guard todays.contains(where: { now >= $0.start.addingTimeInterval(-sessionStartGrace) }) else { return today }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
    }

    /// True when a session of the current meetings has started, today or on the two days before (as far
    /// back as the tracker gives results, `TrackingEngine.reconcile`).
    private static func hasStarted(_ entry: TimetableEntry, now: Date, calendar: Calendar) -> Bool {
        guard let first = calendar.date(byAdding: .day, value: -2, to: now) else { return false }
        return Schedule(places: [], meetings: currentMeetings(entry, calendar: calendar))
            .occurrences(from: first, days: 3, calendar: calendar)
            .contains { $0.start <= now }
    }

    /// The current meetings, cut so their term ends the day before `today` (they keep their ids).
    static func retire(_ entry: TimetableEntry, today: Date, calendar: Calendar) -> [ClassMeeting] {
        let yesterdayEnd = calendar.startOfDay(for: today).addingTimeInterval(-1)
        return currentMeetings(entry, calendar: calendar).map { m in
            var r = m
            r.termEnd = min(m.termEnd, yesterdayEnd)
            return r
        }
    }

    /// The middle of a day. A change that starts later is noon to noon: the old times stop at noon of their last
    /// day and the new ones start at noon of their first. In any other time zone those are still two days in a
    /// row, so a class is never on twice, or not at all, on the day it changes.
    private static func noon(_ day: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? calendar.startOfDay(for: day).addingTimeInterval(43_200)
    }

    private static func noonBefore(_ day: Date, calendar: Calendar) -> Date {
        let midnight = calendar.startOfDay(for: day)
        return noon(calendar.date(byAdding: .day, value: -1, to: midnight) ?? midnight.addingTimeInterval(-1), calendar: calendar)
    }

    /// These meetings, none of them on `day` or later. One that would have started later goes.
    private static func cut(_ meetings: [ClassMeeting], before day: Date, calendar: Calendar) -> [ClassMeeting] {
        let last = noonBefore(day, calendar: calendar)
        return meetings.compactMap { m -> ClassMeeting? in
            guard m.termEnd > last else { return calendar.startOfDay(for: m.termStart) <= m.termEnd ? m : nil }
            var r = m
            r.termEnd = last
            return calendar.startOfDay(for: m.termStart) <= last ? r : nil
        }
    }

    // MARK: A change that is still to come

    /// The class as it is from today on, one entry for each stretch with its own times, first to last. Usually
    /// that's just `entry`. While a change is still to come, what goes on until then comes first, with the term it
    /// still has and an id of its own (`<classID>#r<revision>`; `classID(fromMeetingID:)` gives the class).
    static func periods(_ entry: TimetableEntry, now: Date, calendar: Calendar) -> [TimetableEntry] {
        let today = calendar.startOfDay(for: now)
        let running = entry.retired.filter { $0.termEnd >= today }
        guard !entry.isArchived, !running.isEmpty, let from = entry.effectiveFrom else { return [entry] }
        let before = byRevision(running).map { id, meetings -> TimetableEntry in
            var e = entry
            e.id = id
            e.placeID = meetings[0].placeID
            e.weekdays = meetings.map(\.weekday)
            (e.startMinute, e.endMinute) = (meetings[0].startMinute, meetings[0].endMinute)
            e.dayTimes = [:]
            for m in meetings {
                var day = DayTime(room: entry.dayTimes[m.weekday]?.room)
                if m.startMinute != e.startMinute || m.endMinute != e.endMinute {
                    day.startMinute = m.startMinute
                    day.endMinute = m.endMinute
                }
                if day != DayTime() { e.dayTimes[m.weekday] = day }
            }
            e.termStart = meetings.map(\.termStart).min() ?? entry.termStart
            e.termEnd = calendar.startOfDay(for: meetings.map(\.termEnd).max() ?? entry.termEnd)
            e.recurrence = MeetingRecurrence.resolved(meetings[0].recurrence)
            e.effectiveFrom = nil
            e.retired = []
            return e
        }
        var current = entry
        // From tomorrow: an ordinary edit after today's class, which is no reason to call it another period.
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), calendar.startOfDay(for: from) > tomorrow { current.termStart = max(entry.termStart, from) }
        return before + [current]
    }

    /// The periods to show: the one that's on now first, then what is still to come. One with no classes left
    /// says nothing any more, and neither does one that would start after the class's last day.
    static func shownPeriods(_ entry: TimetableEntry, now: Date, calendar: Calendar) -> [TimetableEntry] {
        let all = periods(entry, now: now, calendar: calendar)
        guard let current = all.last, all.count > 1 else { return all }
        let today = CalendarDay(now, calendar: calendar), minute = ClassTime.minute(of: now, calendar: calendar)
        let running = all.dropLast().filter { p in
            ClassDays.all(weekdays: Set(p.weekdays), recurrence: p.recurrence, from: max(today, CalendarDay(p.termStart, calendar: calendar)),
                          to: CalendarDay(p.termEnd, calendar: calendar), calendar: calendar)
                .contains { $0 > today || (p.times.end(on: $0.weekday(in: calendar)) ?? p.endMinute) > minute }
        }
        let comes = calendar.startOfDay(for: firstDay(current)) <= calendar.startOfDay(for: current.termEnd)
        return running + (comes || running.isEmpty ? [current] : [])
    }

    /// The first day a period's times are for.
    static func firstDay(_ period: TimetableEntry) -> Date { max(period.termStart, period.effectiveFrom ?? period.termStart) }

    /// The meetings of each revision, by weekday, the revision that starts first at the front.
    private static func byRevision(_ meetings: [ClassMeeting]) -> [(id: String, meetings: [ClassMeeting])] {
        Dictionary(grouping: meetings) { m in m.id.range(of: "#d", options: .backwards).map { String(m.id[..<$0.lowerBound]) } ?? m.id }
            .map { (id: $0.key, meetings: $0.value.sorted { $0.weekday < $1.weekday }) }
            .sorted { ($0.meetings[0].termEnd, $0.id) < ($1.meetings[0].termEnd, $1.id) }
    }

    /// An edit while a change is still to come is one to the times after it, which are the ones in the form. What
    /// goes on until then keeps its times, and follows the edit in its name, place, and first and last day.
    private static func followRunning(_ result: inout TimetableEntry, _ old: TimetableEntry, cutover: Date, calendar: Calendar) {
        let running = old.retired.filter { $0.termEnd >= cutover }
        guard !running.isEmpty else { return }
        let edited = result
        let first = max(cutover, calendar.startOfDay(for: edited.termStart)), last = calendar.startOfDay(for: edited.termEnd)
        let startsLater = first > cutover && !calendar.isDate(old.termStart, inSameDayAs: edited.termStart)
        guard edited.placeID != old.placeID || startsLater else {
            // Never cut into what has been.
            let end = max(last, noonBefore(cutover, calendar: calendar))
            result.retired = old.retired.compactMap { m -> ClassMeeting? in
                guard m.termEnd >= cutover else { return m }
                var m = m
                m.className = edited.name
                m.termEnd = min(m.termEnd, end)
                return calendar.startOfDay(for: m.termStart) <= m.termEnd ? m : nil
            }
            return
        }
        // Past classes keep their place, so the coming ones need ids of their own.
        var retired = cut(old.retired, before: cutover, calendar: calendar)
        var revision = edited.revision
        for one in byRevision(running) {
            revision += 1
            let next = revision
            retired += one.meetings.compactMap { m -> ClassMeeting? in
                var m = m
                m.id = meetingID(classID: old.id, revision: next, weekday: m.weekday)
                m.className = edited.name
                m.placeID = edited.placeID
                m.termStart = max(m.termStart, first)
                m.termEnd = min(m.termEnd, last)
                return calendar.startOfDay(for: m.termStart) <= m.termEnd ? m : nil
            }
        }
        result.retired = retired
        result.revision = revision + 1
    }

    // MARK: Edits

    /// Applies an edit made at `now` (pure: the caller passes the clock). `edited` carries the new
    /// name, place, days, times and term; history (`revision`, `effectiveFrom`, `retired`) is
    /// taken from `old`. The cutover day is today, or tomorrow when today's session of the class
    /// has already started (`cutoverDay`).
    ///
    /// - Only the name changed: same meetings, renamed (a typo fix is not a new class).
    /// - Anything else changed and the class had days before the cutover: old meetings retire
    ///   (term ends the day before the cutover), a new revision starts on the cutover day.
    /// - Anything else changed but the class had no days before the cutover: replaced in place. If that
    ///   gives it a session that has already started (added for 14:00, moved to 12:00 at 13:00), it gets
    ///   new meeting ids all the same: like a class added now, it isn't asked about what was before.
    ///
    /// - Parameter start: the first day of the new times, when they come from a calendar. Everything the class has
    ///   goes on until the day before, and nothing it had after that stays. Never before the cutover day.
    static func applyEdit(old: TimetableEntry, edited: TimetableEntry, now: Date, calendar: Calendar, startingOn start: Date? = nil) -> TimetableEntry {
        var result = edited
        result.id = old.id
        result.revision = old.revision
        result.effectiveFrom = old.effectiveFrom
        result.retired = old.retired
        result.archivedAt = old.archivedAt

        // Every day the class can be on. Another room on a day isn't another class.
        let days = Set(edited.weekdays).union(edited.recurrence.dateWeekdays(calendar: calendar) ?? [])
        let schedulingChanged = Set(old.weekdays) != Set(edited.weekdays)
            || !old.times.isSame(as: edited.times, on: days)
            || old.placeID != edited.placeID
            || !calendar.isDate(old.termStart, inSameDayAs: edited.termStart)
            || !calendar.isDate(old.termEnd, inSameDayAs: edited.termEnd)
            || old.recurrence != edited.recurrence
        let cutover = cutoverDay(old, now: now, calendar: calendar)
        if let start, schedulingChanged || old.retired.contains(where: { $0.termEnd >= cutover }) {
            let first = max(calendar.startOfDay(for: start), cutover)
            result.retired = cut(allMeetings(old, calendar: calendar), before: first, calendar: calendar)
            result.revision = old.revision + 1
            result.effectiveFrom = noon(first, calendar: calendar)
            return result
        }
        guard schedulingChanged else {
            if old.name != edited.name { followRunning(&result, old, cutover: cutover, calendar: calendar) }
            return result
        }
        guard hasPast(old, today: cutover, calendar: calendar) else {
            if hasStarted(result, now: now, calendar: calendar) { result.revision = old.revision + 1 }
            followRunning(&result, old, cutover: cutover, calendar: calendar)
            return result
        }

        result.retired = old.retired + retire(old, today: cutover, calendar: calendar)
        result.revision = old.revision + 1
        result.effectiveFrom = cutover
        return result
    }

    /// Deleting a class: past sessions keep their meetings (retired), nothing from today on.
    /// Returns nil when the class never had a past day, so it can be removed outright.
    ///
    /// - Parameter photos: my class photos. Today's class stays when one of them counts it: my Crews already have it.
    static func archive(_ entry: TimetableEntry, today: Date, calendar: Calendar, photos: [PhotoRecord] = []) -> TimetableEntry? {
        guard !entry.isArchived else { return entry }
        var entry = entry
        let cutover = cutoverDay(entry, now: today, calendar: calendar)
        let end = countsToday(entry, photos: photos, now: today, calendar: calendar) ? cutover : today
        // What would go on until a later change stops too.
        entry.retired = cut(entry.retired, before: cutover, calendar: calendar)
        guard hasPast(entry, today: end, calendar: calendar) else {
            return entry.retired.isEmpty ? nil : {
                var e = entry
                e.archivedAt = today
                return e
            }()
        }
        var e = entry
        e.retired = entry.retired + retire(entry, today: end, calendar: calendar)
        e.archivedAt = today
        return e
    }

    /// A photo already counts today's class.
    static func countsToday(_ entry: TimetableEntry, photos: [PhotoRecord], now: Date, calendar: Calendar) -> Bool {
        Schedule(places: [], meetings: allMeetings(entry, calendar: calendar)).occurrences(on: now, calendar: calendar).contains { occ in
            photos.contains {
                $0.occurrenceID == occ.id && Attendance.isInPhotoWindow($0.takenAt, scheduledStart: occ.start, scheduledEnd: occ.end)
            }
        }
    }

    // MARK: Timetable -> Schedule

    /// The tracker schedule for the timetable.
    ///
    /// - Every timetable meeting (retired and current), never a test.
    /// - Timetable places: rings always, buildings only when some meeting uses them.
    /// - Test classes (`isTest`) and their places are carried over from `existing` unchanged.
    /// - "Not on this week" marks are carried over from `existing` and follow their class through an
    ///   edit (`carriedMarks`).
    static func schedule(entries: [TimetableEntry], places: [WatchedPlace], preserving existing: Schedule,
                         calendar: Calendar, now: Date = .now) -> Schedule {
        let tests = existing.meetings.filter(\.isTest)
        var meetings = entries
            .sorted { $0.id < $1.id }
            .flatMap { allMeetings($0, calendar: calendar) }
        let used = Set(meetings.map(\.placeID))
        var outPlaces = places
            .filter { $0.kind != .building || used.contains($0.id) }
            .sorted { $0.id < $1.id }
        let testPlaceIDs = Set(tests.map(\.placeID))
        for place in existing.places where testPlaceIDs.contains(place.id) && !outPlaces.contains(where: { $0.id == place.id }) {
            outPlaces.append(place)
        }
        meetings += tests
        var schedule = Schedule(places: outPlaces, meetings: meetings)
        schedule.notOn = carriedMarks(existing.notOn, into: schedule, now: now, calendar: calendar)
        return schedule
    }

    /// The marks after a timetable edit. An edit can give a class new meeting ids (a new revision),
    /// which would silently put a marked session back on, so a mark on a class that hasn't ended moves
    /// to the class's session on the same day in the new `schedule`, with its new time. If the class no
    /// longer meets that day (moved or deleted), there is nothing left to mark and it goes. Marks on
    /// classes that are over are history and never change.
    static func carriedMarks(_ marks: NotOnThisWeek?, into schedule: Schedule, now: Date,
                             calendar: Calendar) -> NotOnThisWeek? {
        guard let marks else { return nil }
        let carried = marks.entries.compactMap { e -> NotOnThisWeek.Entry? in
            guard e.scheduledEnd > now else { return e }
            let sameClass = schedule.occurrences(on: e.scheduledStart, calendar: calendar, includingNotOn: true)
                .filter { classID(fromMeetingID: $0.meeting.id) == classID(fromMeetingID: e.meetingID) }
            guard let occ = sameClass.first(where: { $0.id == e.id }) ?? sameClass.first else { return nil }
            return NotOnThisWeek.Entry(id: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start,
                                       scheduledEnd: occ.end, markedAt: e.markedAt, breakID: e.breakID)
        }
        return carried.isEmpty ? nil : NotOnThisWeek(entries: carried)
    }

    // MARK: Places

    /// The nearest place of `kind` within `placeReuseDistance` of the pin, if any.
    static func matchingPlace(latitude: Double, longitude: Double, in places: [WatchedPlace],
                              kind: WatchedPlace.Kind = .building) -> WatchedPlace? {
        let pin = CLLocation(latitude: latitude, longitude: longitude)
        return places
            .filter { $0.kind == kind }
            .map { ($0, $0.distance(to: pin)) }
            .filter { $0.1 <= placeReuseDistance }
            .min { $0.1 < $1.1 }?.0
    }

    /// Term ranges for the full-term badge, one per timetable class (from its meetings).
    static func termRanges(for schedule: Schedule, calendar: Calendar) -> [TermRangeValue] {
        let byClass = Dictionary(grouping: schedule.meetings.filter { !$0.isTest }) { classID(fromMeetingID: $0.id) }
        return byClass.compactMap { classID, meetings in
            guard let start = meetings.map(\.termStart).min(), let last = meetings.map(\.termEnd).max() else { return nil }
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) ?? last
            return TermRangeValue(classID: classID, name: meetings.first?.className ?? classID,
                                  start: calendar.startOfDay(for: start), end: end)
        }
        .sorted { $0.classID < $1.classID }
    }
}

/// A class's term, from its meetings. `SessionAdapter.terms` turns it into `ClassDomain.TermRange`.
struct TermRangeValue: Equatable {
    var classID: String
    var name: String
    var start: Date
    /// Exclusive: midnight after the last day.
    var end: Date
}
