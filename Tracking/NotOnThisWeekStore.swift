import Foundation
import ClassDomain

/// "Not on this week" for one class (stage 7; docs/PRODUCT.md, "How a class counts"). The screens' one
/// door to it: marks are kept in the tracker's `Schedule` (`Schedule.notOn`), and every change
///
/// - takes the class out of (or back into) reminders, the camera window, tracking, the backfill and
///   "classes left" (`Schedule.occurrences`);
/// - sends the flagged summary to every Crew, or withdraws it (`AppDataModel.reload`).
///
/// To list classes including the ones that are off, use
/// `Schedule.occurrences(from:days:calendar:includingNotOn: true)` with `isMarked`.
/// It works on my real timetable: in fake data mode nothing on screen changes.
@MainActor
enum NotOnThisWeekStore {
    static func isMarked(_ occurrenceID: String) -> Bool {
        TrackingEngine.shared.schedule.notOnIDs.contains(occurrenceID)
    }

    /// A class can be marked, or the mark undone, until it ends.
    static func canChange(_ occ: ClassOccurrence, now: Date = .now) -> Bool {
        NotOnThisWeek.canChange(occ.end, at: now)
    }

    /// "It's not on this week". Throws `NotOnThisWeekError` (its `message` is ready to show) when the
    /// class is over.
    static func mark(_ occ: ClassOccurrence, now: Date = .now) throws {
        var schedule = TrackingEngine.shared.schedule
        try schedule.markNotOn(occ, at: now)
        save(schedule, occurrenceID: occ.id, event: "not_on.mark")
        ClassReminders.clear(occurrenceID: occ.id)   // also one already on the Lock Screen
    }

    /// "Undo". Throws `NotOnThisWeekError` when the class is over.
    static func undo(_ occurrenceID: String, now: Date = .now) throws {
        var schedule = TrackingEngine.shared.schedule
        try schedule.undoNotOn(occurrenceID, at: now)
        save(schedule, occurrenceID: occurrenceID, event: "not_on.undo")
    }

    private static func save(_ schedule: Schedule, occurrenceID: String, event: String) {
        TrackingEngine.shared.schedule = schedule   // reschedules the reminders
        TrackingLog.write(event, ["occurrence": occurrenceID])
        AppDataModel.shared.reload()
    }
}
