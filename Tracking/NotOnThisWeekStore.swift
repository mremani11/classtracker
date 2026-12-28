import Foundation
import ClassDomain
import ClassSync

/// "Not on this week" for one class (stage 7; docs/PRODUCT.md, "How a class counts"). The screens' one
/// door to it.
///
/// **From a calendar of my week** (stage 4's Me), with real or fake data: list with `classes(in:)`, mark
/// and undo with `set(_:for:)`. In fake data mode that changes the fake Crews (their snapshots update),
/// until the fake data is seeded again.
///
/// **From the timetable** (stage 7), which is always my real one: `mark(_:)` and `undo(_:)`.
///
/// Real marks are kept in the tracker's `Schedule` (`Schedule.notOn`), and every change
/// - takes the class out of (or back into) reminders, the camera window, tracking, the backfill and
///   "classes left" (`Schedule.occurrences`);
/// - sends the flagged summary to every Crew, or withdraws it (`AppDataModel.reload`).
@MainActor
enum NotOnThisWeekStore {
    // MARK: My week, real or fake

    /// My classes starting in `interval`, past and upcoming, marked ones included
    /// (`PlannedClass.notOnThisWeek`), in order. Test classes only while they count.
    static func classes(in interval: DateInterval, now: Date = .now, calendar: Calendar = .current) -> [PlannedClass] {
        if DataFlags.useFakeData { return SocialModel.shared.fakeClasses(in: interval, now: now) }
        return classes(in: interval, schedule: TrackingEngine.shared.schedule,
                       countTestClasses: DataFlags.countTestClasses, calendar: calendar)
    }

    /// The same from a given timetable (pure).
    nonisolated static func classes(in interval: DateInterval, schedule: Schedule, countTestClasses: Bool,
                        calendar: Calendar) -> [PlannedClass] {
        let first = calendar.startOfDay(for: interval.start)
        let days = (calendar.dateComponents([.day], from: first, to: interval.end).day ?? 0) + 1
        let marked = schedule.notOnIDs
        return schedule.occurrences(from: first, days: days, calendar: calendar, includingNotOn: true)
            .filter { interval.start <= $0.start && $0.start < interval.end && (countTestClasses || !$0.meeting.isTest) }
            .map { occ in
                PlannedClass(id: occ.id, classID: TimetableConversion.classID(fromMeetingID: occ.meeting.id),
                             classLabel: occ.meeting.className, scheduledStart: occ.start, scheduledEnd: occ.end,
                             isTest: countTestClasses ? false : occ.meeting.isTest, notOnThisWeek: marked.contains(occ.id))
            }
    }

    /// Marks a class (`true`) or undoes the mark (`false`), by its id (`PlannedClass.id`,
    /// `SessionSummary.id`). Nil = done, otherwise the message to show (the class is over).
    @discardableResult
    static func set(_ notOn: Bool, for occurrenceID: String, now: Date = .now) async -> String? {
        if DataFlags.useFakeData { return await SocialModel.shared.setFakeNotOn(notOn, for: occurrenceID, now: now) }
        do {
            if notOn {
                guard let occ = TrackingEngine.shared.schedule.occurrence(id: occurrenceID) else { return noSuchClass }
                try mark(occ, now: now)
            } else {
                try undo(occurrenceID, now: now)
            }
            return nil
        } catch {
            return SocialErrorText.message(for: error)
        }
    }

    static let noSuchClass = "That class isn't in your timetable any more."

    // MARK: My real timetable

    static func isMarked(_ occurrenceID: String) -> Bool {
        TrackingEngine.shared.schedule.notOnIDs.contains(occurrenceID)
    }

    /// A class can be marked, or the mark undone, until it ends.
    static func canChange(_ occ: ClassOccurrence, now: Date = .now) -> Bool {
        NotOnThisWeek.canChange(occ.end, at: now)
    }

    /// Classes with a photo, a note or a result from location. They can't be off as well.
    static var withResult: Set<String> {
        PhotoStore.shared.savedOccurrenceIDs
            .union(ClassReminders.settled(records: VisitStore.all(), resolutions: ResolutionStore.shared.all()))
    }

    /// "It's not on this week". Throws `NotOnThisWeekError` (its `message` is ready to show) when the
    /// class is over or has a result.
    static func mark(_ occ: ClassOccurrence, now: Date = .now) throws {
        guard isMarked(occ.id) || !withResult.contains(occ.id) else { throw NotOnThisWeekError.hasResult }
        var schedule = TrackingEngine.shared.schedule
        try schedule.markNotOn(occ, at: now)
        save(schedule, occurrenceID: occ.id, event: "not_on.mark")
        ClassReminders.clear(occurrenceID: occ.id)   // also one already on the Lock Screen
    }

    /// "Undo", also for one class of a break. Throws `NotOnThisWeekError` when the class is over.
    static func undo(_ occurrenceID: String, now: Date = .now) throws {
        var schedule = TrackingEngine.shared.schedule
        let entry = schedule.notOn?.entry(occurrenceID)
        try schedule.undoNotOn(occurrenceID, at: now)
        if let entry { try BreakStore.putBackOn(entry) }
        if let entry, let record = recordAfterUndo(entry, undoneAt: now) { VisitStore.put(record) }
        save(schedule, occurrenceID: occurrenceID, event: "not_on.undo")
    }

    /// The record to save with this undo, if any, given the Location setting and the timetable.
    static func recordAfterUndo(_ entry: NotOnThisWeek.Entry, undoneAt now: Date) -> VisitRecord? {
        partUnwatchedRecord(entry, existing: VisitStore.get(entry.id), undoneAt: now,
                            createsRecord: LocationSetting.isOn
                                && !ResultBackfill.predatesTimetable(meetingID: entry.meetingID, start: entry.scheduledStart))
    }

    /// The class had started: the tracker wasn't watching until now, so its record says so and it can't
    /// end Missed on the minutes that are left. Nil when nothing was missed (pure).
    ///
    /// - Parameter createsRecord: whether to make a record when there is none. Not with location off
    ///   (nothing would finish it) nor for a class added to the timetable after it started (it gets no
    ///   result): the photo path takes only classes without a record, so a needless one loses the photo.
    nonisolated static func partUnwatchedRecord(_ entry: NotOnThisWeek.Entry, existing: VisitRecord?, undoneAt now: Date,
                                                createsRecord: Bool = true) -> VisitRecord? {
        guard NotOnThisWeek.undoLeavesGap(scheduledStart: entry.scheduledStart, undoneAt: now),
              existing != nil || createsRecord else { return nil }
        var record = existing ?? VisitRecord(occurrenceID: entry.id, meetingID: entry.meetingID,
                                             scheduledStart: entry.scheduledStart, scheduledEnd: entry.scheduledEnd)
        record.partUnwatched = true
        return record
    }

    private static func save(_ schedule: Schedule, occurrenceID: String, event: String) {
        TrackingEngine.shared.schedule = schedule   // reschedules the reminders
        TrackingLog.write(event, ["occurrence": occurrenceID])
        AppDataModel.shared.reload()
    }
}
