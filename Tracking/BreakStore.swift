import Foundation
import ClassDomain

/// My breaks ("No classes from … to …"), kept on this phone under a key of their own. The rules are
/// `ClassDomain.ClassBreaks`; the classes in them are ordinary "Not on this week" marks in the tracker's
/// `Schedule`, which is also all the Crews get.
///
/// Every save of the schedule goes over the breaks again (`TrackingEngine.schedule`), so a class added, moved
/// or imported later is off too.
@MainActor
enum BreakStore {
    nonisolated static let key = "breaks.v1"

    /// Nil: there are breaks, but they can't be read. Never the same as none.
    nonisolated static func read(from defaults: UserDefaults = AppGroup.defaults) -> ClassBreaks? {
        guard defaults.data(forKey: key) != nil else { return ClassBreaks() }
        return SavedJSON.read(ClassBreaks.self, key: key, from: defaults)
    }

    /// Throws `ClassBreakError`.
    static func add(from first: CalendarDay, to last: CalendarDay, now: Date = .now, calendar: Calendar = .current) throws {
        var breaks = try current()
        try breaks.add(from: first, to: last, now: now, calendar: calendar)
        try save(breaks)
        let schedule = TrackingEngine.shared.schedule
        TrackingEngine.shared.schedule = schedule   // marks the classes
        TrackingLog.write("break.add")
        AppDataModel.shared.reload()
    }

    /// From now on: classes that are over stay off, and so do those another break covers. Returns how many are
    /// back on and how many stay off.
    @discardableResult
    static func undo(_ id: String, now: Date = .now, calendar: Calendar = .current) throws -> (back: Int, stillOff: Int) {
        var breaks = try current()
        breaks.undo(id, now: now, calendar: calendar)
        var schedule = TrackingEngine.shared.schedule
        let (back, stillOff) = schedule.undoBreak(id, of: breaks, at: now, calendar: calendar)
        try save(breaks)
        VisitStore.putAll(back.compactMap { NotOnThisWeekStore.recordAfterUndo($0, undoneAt: now) })
        TrackingEngine.shared.schedule = schedule
        TrackingLog.write("break.undo")
        AppDataModel.shared.reload()
        return (back.count, stillOff.count)
    }

    /// One class of a break is on after all. Without this the next save would take it off again. Breaks that
    /// can't be read take nothing off, so then there is nothing to keep.
    static func putBackOn(_ entry: NotOnThisWeek.Entry) throws {
        let day = entry.day
        guard var breaks = read(), breaks.list.contains(where: { $0.contains(day) }) else { return }
        breaks.putBackOn(classID: TimetableConversion.classID(fromMeetingID: entry.meetingID), on: day)
        try save(breaks)
    }

    private static func current() throws -> ClassBreaks {
        guard let breaks = read(), !TrackingEngine.shared.isScheduleUnreadable else { throw ClassBreakError.unreadable }
        return breaks
    }

    private static func save(_ breaks: ClassBreaks) throws {
        AppGroup.defaults.set(try JSONEncoder().encode(breaks), forKey: key)
    }
}

extension NotOnThisWeek.Entry {
    /// The timetable's day. Its start can fall on another one where the phone is now.
    var day: CalendarDay { ClassOccurrence.calendarDay(ofID: id) ?? CalendarDay(scheduledStart, calendar: .current) }
}

extension Schedule {
    /// Takes off every class in a break that hasn't started and has no result (`withResult`). One that is off
    /// already stays as it was marked. Test classes count for nothing and stay on.
    mutating func applyBreaks(_ breaks: ClassBreaks, withResult: Set<String> = [], now: Date, calendar: Calendar = .current) {
        var marks = notOn ?? NotOnThisWeek()
        for one in breaks.list {
            for occ in classes(from: one.first, to: one.last, now: now, calendar: calendar)
            where !withResult.contains(occ.id) && one.covers(classID: TimetableConversion.classID(fromMeetingID: occ.meeting.id), on: CalendarDay(occ.start, calendar: calendar)) {
                try? marks.mark(TimetableOccurrence(id: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start,
                                                    scheduledEnd: occ.end), at: now, breakID: one.id)
            }
        }
        notOn = marks.isEmpty ? nil : marks
    }

    /// The classes a break on these days takes off: not started yet, no test classes, also those off already.
    func classes(from first: CalendarDay, to last: CalendarDay, now: Date, calendar: Calendar = .current) -> [ClassOccurrence] {
        guard let start = first.date(in: calendar), let end = last.date(in: calendar) else { return [] }
        let from = max(start, calendar.startOfDay(for: now))
        let days = (calendar.dateComponents([.day], from: from, to: end).day ?? -1) + 1
        guard days > 0 else { return [] }
        return occurrences(from: from, days: days, calendar: calendar, includingNotOn: true)
            .filter { ClassBreak.canTakeOff($0.start, at: now) && !$0.meeting.isTest }
    }

    /// Puts back what a break took off and hasn't ended, unless another of my `breaks` covers it: then it's that
    /// one's from now on.
    mutating func undoBreak(_ id: String, of breaks: ClassBreaks, at now: Date,
                            calendar: Calendar = .current) -> (back: [NotOnThisWeek.Entry], stillOff: [NotOnThisWeek.Entry]) {
        guard var marks = notOn else { return ([], []) }
        let result = marks.undo(breakID: id, at: now) { entry in
            breaks.other(than: id, covering: TimetableConversion.classID(fromMeetingID: entry.meetingID),
                         on: entry.day)?.id
        }
        notOn = marks.isEmpty ? nil : marks
        return result
    }
}
