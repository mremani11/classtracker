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

    /// From now on: classes that are over stay off.
    static func undo(_ id: String, now: Date = .now, calendar: Calendar = .current) throws {
        var breaks = try current()
        breaks.undo(id, now: now, calendar: calendar)
        var schedule = TrackingEngine.shared.schedule
        let back = schedule.undoBreak(id, at: now)
        try save(breaks)
        VisitStore.putAll(back.compactMap { NotOnThisWeekStore.recordAfterUndo($0, undoneAt: now) })
        TrackingEngine.shared.schedule = schedule
        TrackingLog.write("break.undo")
        AppDataModel.shared.reload()
    }

    /// One class of a break is on after all. Without this the next save would take it off again. Breaks that
    /// can't be read take nothing off, so then there is nothing to keep.
    static func putBackOn(_ entry: NotOnThisWeek.Entry, calendar: Calendar = .current) throws {
        let day = CalendarDay(entry.scheduledStart, calendar: calendar)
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

extension Schedule {
    /// Takes off every class in a break that hasn't started. One that is off already stays as it was marked.
    /// Test classes count for nothing and stay on.
    mutating func applyBreaks(_ breaks: ClassBreaks, now: Date, calendar: Calendar = .current) {
        var marks = notOn ?? NotOnThisWeek()
        for one in breaks.list {
            for occ in classes(from: one.first, to: one.last, now: now, calendar: calendar)
            where one.covers(classID: TimetableConversion.classID(fromMeetingID: occ.meeting.id), on: CalendarDay(occ.start, calendar: calendar)) {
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

    /// Puts back what a break took off and hasn't ended. Returns those classes.
    mutating func undoBreak(_ id: String, at now: Date) -> [NotOnThisWeek.Entry] {
        guard var marks = notOn else { return [] }
        let back = marks.undo(breakID: id, at: now)
        notOn = marks.isEmpty ? nil : marks
        return back
    }
}
