import Foundation
import SwiftData
import ClassDomain

/// Saves a checked import into the timetable. Existing classes are only touched when the user chose
/// "Change mine", or said that a day added for a move goes, and then like any edit: their past classes stay.
///
/// All or nothing: the timetable is saved first, and only then the tracker, the rooms and the "Not on"
/// marks follow. When saving fails, everything is as it was and the check screen says so.
@MainActor
enum ImportSaver {
    /// - Parameter photos: my class photos (nil: the phone's).
    /// - Returns: the days that couldn't be marked "Not on" or put back on, to tell the user.
    /// - Throws: the timetable couldn't be saved. Nothing has changed.
    static func save(_ plan: ImportReview.Plan, in context: ModelContext, now: Date = .now, calendar: Calendar = .current,
                     photos: [PhotoRecord]? = nil,
                     commit: @MainActor (ModelContext) throws -> Void = { try $0.save() },
                     push: @MainActor (ModelContext) -> Void = { TimetableSync.push($0) }) throws -> [ImportReview.Plan.Mark] {
        // What others changed goes first, so undoing ours can't undo theirs.
        if context.hasChanges { try commit(context) }
        guard !TimetableDayTimesStore.isUnreadable() else { throw Problem.dayTimesUnreadable }
        let classes = try context.fetch(FetchDescriptor<TimetableClass>())
        guard !classes.contains(where: \.hasUnreadablePast) else { throw Problem.pastUnreadable }

        // Writing a class also writes its rhythm and the days that differ, which aren't in SwiftData
        // (`TimetableRecurrenceStore`, `TimetableDayTimesStore`).
        let recurrences = AppGroup.defaults.data(forKey: TimetableRecurrenceStore.key)
        let dayTimes = AppGroup.defaults.data(forKey: TimetableDayTimesStore.key)
        var edits: [(before: TimetableEntry, after: TimetableEntry)] = []
        var added: [TimetableClass] = [], changed: [(model: TimetableClass, before: TimetableEntry)] = []
        do {
            for change in plan.inserts {
                let new = TimetableClass(entry: change.entry)
                context.insert(new)
                added.append(new)
            }
            for change in plan.updates {
                guard let old = classes.first(where: { $0.classID == change.entry.id && $0.archivedAt == nil }) else { throw Problem.classIsGone }
                let before = old.entry
                changed.append((old, before))
                let after = TimetableConversion.applyEdit(old: before, edited: change.entry, now: now, calendar: calendar,
                                                          startingOn: change.startsOn?.date(in: calendar))
                edits.append((before, after))
                old.update(from: after)
            }
            for id in plan.removals {
                guard let old = classes.first(where: { $0.classID == id && $0.archivedAt == nil }) else { throw Problem.classIsGone }
                let before = old.entry
                // With classes that have been, it only stops.
                if let archived = TimetableConversion.archive(before, today: now, calendar: calendar, photos: photos ?? PhotoStore.shared.photos) {
                    changed.append((old, before))
                    old.update(from: archived)
                } else {
                    context.delete(old)
                }
            }
            try commit(context)
        } catch {
            // A class can be changed more than once: back to how it was at first.
            for (model, before) in changed.reversed() { model.update(from: before) }
            for model in added { context.delete(model) }
            context.rollback()
            AppGroup.defaults.set(recurrences, forKey: TimetableRecurrenceStore.key)
            AppGroup.defaults.set(dayTimes, forKey: TimetableDayTimesStore.key)
            TrackingLog.write("timetable.import_failed", ["added": plan.inserts.count, "changed": plan.updates.count, "err": "\(type(of: error))"])
            throw error
        }

        for change in plan.inserts where !change.room.isEmpty { ClassRoomStore.set(change.room, for: change.entry.id) }
        // A class that changes later keeps its room until then. As they are now: the first change can replace one
        // that the next one needs.
        let rooms = plan.updates.map { change in change.period.map { ClassRoomStore.rooms(of: $0).shared } }
        for (n, change) in plan.updates.enumerated() {
            if change.startsOn != nil { ClassRoomStore.keep(edits[n].before, until: edits[n].after, now: now, calendar: calendar) }
            if let room = change.room.isEmpty ? rooms[n] : change.room { ClassRoomStore.set(room, for: change.entry.id) }
        }
        FollowedMoveStore.update(adding: plan.links, removing: plan.unlinks, now: now, calendar: calendar)
        push(context)
        TrackingLog.write("timetable.import", ["added": plan.inserts.count, "changed": plan.updates.count, "removed": plan.removals.count, "off": plan.marks.count])

        // "Not on this week", now that the classes exist.
        return plan.marks.filter { !mark($0, now: now, calendar: calendar) }
    }

    private enum Problem: Error {
        /// Deleted while the check screen was open.
        case classIsGone
        case dayTimesUnreadable
        case pastUnreadable
    }

    /// False when that class isn't there or is over.
    private static func mark(_ mark: ImportReview.Plan.Mark, now: Date, calendar: Calendar) -> Bool {
        guard let date = mark.day.date(in: calendar) else { return false }
        let classes = TrackingEngine.shared.schedule.occurrences(on: date, calendar: calendar, includingNotOn: true)
            .filter { mark.classIDs.contains(TimetableConversion.classID(fromMeetingID: $0.meeting.id)) }
        guard !classes.isEmpty else { return false }
        for occ in classes where NotOnThisWeekStore.isMarked(occ.id) == mark.putsBack {
            do {
                if mark.putsBack { try NotOnThisWeekStore.undo(occ.id, now: now) } else { try NotOnThisWeekStore.mark(occ, now: now) }
            } catch { return false }
        }
        return true
    }
}
