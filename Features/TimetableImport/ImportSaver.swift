import Foundation
import SwiftData
import ClassDomain

/// Saves a checked import into the timetable. Existing classes are only touched when the user chose
/// "Change it", and then like any edit: their past classes stay.
@MainActor
enum ImportSaver {
    static func save(_ plan: ImportReview.Plan, in context: ModelContext, now: Date = .now, calendar: Calendar = .current) {
        let classes = (try? context.fetch(FetchDescriptor<TimetableClass>())) ?? []
        for change in plan.inserts {
            context.insert(TimetableClass(entry: change.entry))
        }
        for change in plan.updates {
            guard let old = classes.first(where: { $0.classID == change.entry.id }) else { continue }
            old.update(from: TimetableConversion.applyEdit(old: old.entry, edited: change.entry, now: now, calendar: calendar))
        }
        for change in plan.inserts + plan.updates where !change.room.isEmpty {
            ClassRoomStore.set(change.room, for: change.entry.id)
        }
        TimetableSync.push(context)
        TrackingLog.write("timetable.import", ["added": plan.inserts.count, "changed": plan.updates.count])

        // Days the calendar left out: "Not on this week", now that the classes exist.
        for change in plan.inserts + plan.updates {
            for day in change.daysOff {
                guard let date = day.date(in: calendar) else { continue }
                let classes = TrackingEngine.shared.schedule.occurrences(on: date, calendar: calendar)
                for occ in classes where TimetableConversion.classID(fromMeetingID: occ.meeting.id) == change.entry.id
                    && NotOnThisWeekStore.canChange(occ, now: now) {
                    try? NotOnThisWeekStore.mark(occ, now: now)
                }
            }
        }
    }
}
