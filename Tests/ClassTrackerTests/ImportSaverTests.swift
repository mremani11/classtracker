import XCTest
import SwiftData
import ClassDomain
@testable import ClassTracker

/// Saving an import: everything or nothing, and what didn't work is told.
@MainActor
final class ImportSaverTests: XCTestCase {
    private struct NoSpace: Error {}

    private var schedule = Schedule()
    private var recurrences: Data?
    private var moves: Data?
    private var dayTimes: Data?

    override func setUp() async throws {
        schedule = TrackingEngine.shared.schedule
        recurrences = AppGroup.defaults.data(forKey: TimetableRecurrenceStore.key)
        moves = AppGroup.defaults.data(forKey: FollowedMoveStore.key)
        dayTimes = AppGroup.defaults.data(forKey: TimetableDayTimesStore.key)
    }

    override func tearDown() async throws {
        TrackingEngine.shared.schedule = schedule
        AppGroup.defaults.set(recurrences, forKey: TimetableRecurrenceStore.key)
        AppGroup.defaults.set(moves, forKey: FollowedMoveStore.key)
        AppGroup.defaults.set(dayTimes, forKey: TimetableDayTimesStore.key)
        for id in ["saver-bio", "saver-lab"] { ClassRoomStore.forget(id) }
    }

    private func context() throws -> ModelContext {
        let container = try ModelContainer(for: TimetableClass.self, TimetablePlace.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    /// Every day from today on for a month, so there is always a next class.
    private func entry(_ id: String, _ name: String, _ recurrence: MeetingRecurrence = .weekly) -> TimetableEntry {
        let today = Calendar.current.startOfDay(for: .now)
        return TimetableEntry(id: id, name: name, weekdays: Array(1...7), startMinute: 540, endMinute: 590, termStart: today,
                              termEnd: Calendar.current.date(byAdding: .day, value: 30, to: today)!, recurrence: recurrence)
    }

    private func day(_ offset: Int) -> CalendarDay {
        CalendarDay(Calendar.current.date(byAdding: .day, value: offset, to: .now)!, calendar: .current)
    }

    private func saved(_ context: ModelContext) throws -> [TimetableEntry] {
        try context.fetch(FetchDescriptor<TimetableClass>(sortBy: [SortDescriptor(\.classID)])).map(\.entry)
    }

    func testAFailedSaveChangesNothingAndIsReported() throws {
        let context = try context()
        let old = entry("saver-bio", "BIO 201")
        context.insert(TimetableClass(entry: old))
        try context.save()

        var changed = old
        changed.startMinute = 600
        changed.endMinute = 650
        changed.recurrence = .everyTwoWeeks(anchor: day(0))
        let plan = ImportReview.Plan(inserts: [.init(entry: entry("saver-lab", "BIO lab", .everyTwoWeeks(anchor: day(0))), room: "SCI 1")],
                                     updates: [.init(entry: changed, room: "SCI 2")],
                                     marks: [.init(day: day(1), classIDs: ["saver-bio"], name: "BIO 201")])
        var pushed = false
        XCTAssertThrowsError(try ImportSaver.save(plan, in: context, commit: { _ in throw NoSpace() }, push: { _ in pushed = true }))
        XCTAssertFalse(pushed, "the tracker never hears of it")
        XCTAssertEqual(try saved(context), [old])
        XCTAssertFalse(context.hasChanges, "nothing left that a later save would write after all")
        XCTAssertEqual(TimetableRecurrenceStore.recurrence(for: "saver-lab"), .weekly)
        XCTAssertEqual(ClassRoomStore.room(for: "saver-bio"), "")

        // And then it works.
        _ = try ImportSaver.save(ImportReview.Plan(inserts: plan.inserts, updates: plan.updates), in: context, push: { _ in })
        XCTAssertEqual(try saved(context).map(\.startMinute), [600, 540])
        XCTAssertEqual(ClassRoomStore.room(for: "saver-lab"), "SCI 1")
    }

    func testAFailedSaveKeepsTheTimesOfEachDay() throws {
        AppGroup.defaults.removeObject(forKey: TimetableDayTimesStore.key)
        let context = try context()
        var old = entry("saver-bio", "BIO 201")
        old.dayTimes = [6: DayTime(startMinute: 600, endMinute: 650)]
        context.insert(TimetableClass(entry: old))
        try context.save()
        XCTAssertEqual(try saved(context), [old])

        var changed = old
        changed.dayTimes = [6: DayTime(startMinute: 700, endMinute: 750)]
        let plan = ImportReview.Plan(updates: [.init(entry: changed, room: "")])
        XCTAssertThrowsError(try ImportSaver.save(plan, in: context, commit: { _ in throw NoSpace() }, push: { _ in }))
        XCTAssertEqual(try saved(context), [old])
        _ = try ImportSaver.save(plan, in: context, push: { _ in })
        XCTAssertEqual(try saved(context).map { $0.times.start(on: 6) }, [700])

        // Times that can't be read: nothing is saved over them.
        AppGroup.defaults.set(Data("?".utf8), forKey: TimetableDayTimesStore.key)
        defer { AppGroup.defaults.removeObject(forKey: TimetableDayTimesStore.key + ".unreadable") }
        XCTAssertThrowsError(try ImportSaver.save(plan, in: context, push: { _ in }))
        XCTAssertEqual(AppGroup.defaults.data(forKey: TimetableDayTimesStore.key), Data("?".utf8))
    }

    func testAClassDeletedMeanwhileFailsTheWholeImport() throws {
        let context = try context()
        let plan = ImportReview.Plan(inserts: [.init(entry: entry("saver-lab", "BIO lab"), room: "")],
                                     updates: [.init(entry: entry("saver-bio", "BIO 201"), room: "")])
        XCTAssertThrowsError(try ImportSaver.save(plan, in: context, push: { _ in }))
        XCTAssertEqual(try saved(context), [])
    }

    func testAClassAnImportRemovesKeepsTheDayAPhotoCounts() throws {
        let now = Calendar.current.date(bySettingHour: 9, minute: 10, second: 0, of: .now)!
        let bio = entry("saver-bio", "BIO 201", .exactDates([day(0), day(3)]))
        func starts(_ entry: TimetableEntry) -> [ClassOccurrence] {
            Schedule(places: [], meetings: TimetableConversion.allMeetings(entry, calendar: .current)).occurrences(from: now, days: 7)
        }
        let today = try XCTUnwrap(starts(bio).first)
        let photo = PhotoRecord(id: "p1", occurrenceID: today.id, classID: today.meeting.id, className: "BIO 201", takenAt: now, archiveBytes: 1, shareBytes: 1)
        for photos in [[photo], []] {
            let context = try context()
            context.insert(TimetableClass(entry: bio))
            try context.save()
            _ = try ImportSaver.save(ImportReview.Plan(removals: ["saver-bio"]), in: context, now: now, photos: photos, push: { _ in })
            XCTAssertEqual(try saved(context).flatMap(starts).map(\.id), photos.isEmpty ? [] : [today.id])
        }
    }

    func testADayThatIsTakenBackGoesAndItsUsualDayIsOnAgain() throws {
        TrackingEngine.shared.schedule = Schedule()
        let context = try context()
        let bio = entry("saver-bio", "BIO 201"), extra = entry("saver-lab", "BIO 201", .exactDates([day(3)]))
        let push: @MainActor (ModelContext) -> Void = { context in
            let entries = ((try? context.fetch(FetchDescriptor<TimetableClass>())) ?? []).map(\.entry)
            TrackingEngine.shared.schedule = TimetableConversion.schedule(entries: entries, places: [], preserving: TrackingEngine.shared.schedule,
                                                                          calendar: .current)
        }
        let link = FollowedMove(classID: "saver-bio", from: day(2), usualStart: 540, to: day(3), startMinute: 540, endMinute: 590, addedID: "saver-lab")
        let mark = ImportReview.Plan.Mark(day: day(2), classIDs: ["saver-bio"], name: "BIO 201")
        XCTAssertEqual(try ImportSaver.save(ImportReview.Plan(inserts: [.init(entry: bio, room: ""), .init(entry: extra, room: "SCI 1")], marks: [mark], links: [link]),
                                            in: context, push: push), [])
        XCTAssertEqual(FollowedMoveStore.all().filter { $0.addedID == "saver-lab" }, [link])
        func marks() -> [CalendarDay] { (TrackingEngine.shared.schedule.notOn?.entries ?? []).map { CalendarDay($0.scheduledStart, calendar: .current) } }
        XCTAssertEqual(marks(), [day(2)])

        var back = mark
        back.putsBack = true
        let plan = ImportReview.Plan(marks: [back], removals: ["saver-lab"], unlinks: [link])
        // A failed save leaves all of it.
        XCTAssertThrowsError(try ImportSaver.save(plan, in: context, commit: { _ in throw NoSpace() }, push: push))
        XCTAssertEqual(try saved(context).map(\.id), ["saver-bio", "saver-lab"])
        XCTAssertEqual(FollowedMoveStore.all().filter { $0.addedID == "saver-lab" }, [link])
        XCTAssertEqual(marks(), [day(2)])

        XCTAssertEqual(try ImportSaver.save(plan, in: context, push: push), [])
        XCTAssertEqual(try saved(context).map(\.id), ["saver-bio"], "it had no past, so nothing of it stays")
        XCTAssertEqual(marks(), [])
        XCTAssertEqual(FollowedMoveStore.all().filter { $0.addedID == "saver-lab" }, [])
    }

    /// Saved as one class with two times; the day that changes is "Not on" next time and was moved after that.
    func testAChangedDayKeepsItsMarkItsMoveAndItsClass() throws {
        TrackingEngine.shared.schedule = Schedule()
        AppGroup.defaults.removeObject(forKey: TimetableDayTimesStore.key)
        let context = try context(), calendar = Calendar.current
        func weekday(_ offset: Int) -> Int { day(offset).weekday(in: calendar)! }
        // Today + 2 and + 9 are the changing days, + 4 the other one.
        var bio = entry("saver-bio", "BIO 201")
        bio.weekdays = [weekday(2), weekday(4)].sorted()
        bio.dayTimes = [weekday(2): DayTime(startMinute: 600, endMinute: 650)]
        bio.termStart = calendar.date(byAdding: .day, value: -21, to: bio.termStart)!
        let extra = entry("saver-lab", "BIO 201", .exactDates([day(10)]))
        let push: @MainActor (ModelContext) -> Void = { context in
            let entries = ((try? context.fetch(FetchDescriptor<TimetableClass>())) ?? []).map(\.entry)
            TrackingEngine.shared.schedule = TimetableConversion.schedule(entries: entries, places: [], preserving: TrackingEngine.shared.schedule,
                                                                          calendar: .current)
        }
        let link = FollowedMove(classID: "saver-bio", from: day(9), usualStart: 600, to: day(10), startMinute: 540, endMinute: 590, addedID: "saver-lab")
        let marks = [2, 9].map { ImportReview.Plan.Mark(day: day($0), classIDs: ["saver-bio"], name: "BIO 201") }
        XCTAssertEqual(try ImportSaver.save(ImportReview.Plan(inserts: [.init(entry: bio, room: ""), .init(entry: extra, room: "")], marks: marks, links: [link]),
                                            in: context, push: push), [])

        func found(_ offset: Int, _ start: Int) -> ImportedClass {
            ImportedClass(name: "BIO 201", weekdays: [weekday(offset)], startMinute: start, endMinute: start + 50, recurrence: .weekly)
        }
        var review = ImportReview(result: TimetableImportResult(classes: TimetableImport.ordered([found(2, 840), found(4, 540)])),
                                  existing: try saved(context), marked: ["saver-bio": [day(2), day(9)]], followed: [link])
        XCTAssertEqual(review.items.map(\.match), [.differs(existingID: "saver-bio")])
        XCTAssertFalse(review.canKeepApart(review.items[0]))
        review.change(review.items[0].id) { $0.decision = .replace }
        XCTAssertEqual(try ImportSaver.save(try XCTUnwrap(review.plan()), in: context, push: push), [])

        let after = try saved(context)
        XCTAssertEqual(after.map(\.id), ["saver-bio", "saver-lab"], "the same classes, so the same streak")
        XCTAssertEqual(after[0].times.start(on: weekday(2)), 840)
        XCTAssertEqual(after[0].times.start(on: weekday(4)), 540)
        XCTAssertEqual(FollowedMoveStore.all().filter { $0.addedID == "saver-lab" }, [link])
        let schedule = TrackingEngine.shared.schedule
        let off = schedule.notOn?.entries ?? []
        XCTAssertEqual(off.map { CalendarDay($0.scheduledStart, calendar: calendar) }, [day(2), day(9)])
        XCTAssertEqual(off.map { ClassText.minute(of: $0.scheduledStart, calendar: calendar) }, [840, 840], "with the new time")
        // The weeks before have one class a day, at the old time.
        let past = schedule.occurrences(from: calendar.date(byAdding: .day, value: -14, to: .now)!, days: 14, calendar: calendar)
        XCTAssertEqual(past.count, 4)
        XCTAssertEqual(Set(past.map { ClassText.minute(of: $0.start, calendar: calendar) }), [600, 540])
    }

    /// "Change mine" with times that start in ten days, all the way: what was there before the update is on disk
    /// as the old app wrote it.
    func testTimesThatStartLaterKeepTheClass() throws {
        TrackingEngine.shared.schedule = Schedule()
        AppGroup.defaults.removeObject(forKey: TimetableDayTimesStore.key)
        let context = try context(), calendar = Calendar.current
        var bio = entry("saver-bio", "BIO 201")
        bio.termStart = calendar.date(byAdding: .day, value: -21, to: bio.termStart)!
        let push: @MainActor (ModelContext) -> Void = { context in
            let entries = ((try? context.fetch(FetchDescriptor<TimetableClass>())) ?? []).map(\.entry)
            TrackingEngine.shared.schedule = TimetableConversion.schedule(entries: entries, places: [], preserving: TrackingEngine.shared.schedule,
                                                                          calendar: .current)
        }
        context.insert(TimetableClass(entry: bio))
        try context.save()
        push(context)
        let marks = [2, 12].map { ImportReview.Plan.Mark(day: day($0), classIDs: ["saver-bio"], name: "BIO 201") }
        XCTAssertEqual(try ImportSaver.save(ImportReview.Plan(marks: marks), in: context, push: push), [])
        ClassRoomStore.set("SCI 1", for: "saver-bio")
        let before = TrackingEngine.shared.schedule
        func past(_ schedule: Schedule) -> [ClassOccurrence] {
            schedule.occurrences(from: calendar.date(byAdding: .day, value: -14, to: .now)!, days: 14, calendar: calendar)
        }

        var found = ImportedClass(name: "BIO 201", weekdays: Set(1...7), startMinute: 840, endMinute: 890, recurrence: .weekly)
        found.firstDay = day(10)
        func review() throws -> ImportReview {
            ImportReview(result: TimetableImportResult(classes: TimetableImport.ordered([found])), existing: try saved(context),
                         marked: ["saver-bio": [day(2), day(12)]])
        }
        var first = try review()
        first.change(first.items[0].id) { $0.decision = .replace }
        let plan = try XCTUnwrap(first.plan())
        // A failed save leaves all of it.
        XCTAssertThrowsError(try ImportSaver.save(plan, in: context, commit: { _ in throw NoSpace() }, push: push))
        XCTAssertEqual(try saved(context), [bio])
        XCTAssertEqual(try ImportSaver.save(plan, in: context, push: push), [])

        XCTAssertEqual(try saved(context).map(\.id), ["saver-bio"])
        XCTAssertEqual(ClassRoomStore.room(for: "saver-bio"), "SCI 1")
        let schedule = TrackingEngine.shared.schedule
        XCTAssertEqual(past(schedule).map(\.id), past(before).map(\.id), "photos and results are kept under these")
        XCTAssertEqual(past(schedule).map(\.start), past(before).map(\.start))
        func minute(_ offset: Int) -> [Int] {
            schedule.occurrences(on: day(offset).date(in: calendar)!, calendar: calendar, includingNotOn: true).map(\.meeting.startMinute)
        }
        XCTAssertEqual([1, 9, 10, 20].map(minute), [[540], [540], [840], [840]])
        let off = schedule.notOn?.entries ?? []
        XCTAssertEqual(off.map { CalendarDay($0.scheduledStart, calendar: calendar) }, [day(2), day(12)])
        XCTAssertEqual(off.map { ClassText.minute(of: $0.scheduledStart, calendar: calendar) }, [540, 840])

        // The list: what's on now, and what is coming.
        let shown = ClassNowText(try XCTUnwrap(try saved(context).first)) { _ in nil }
        XCTAssertEqual([shown.now.startMinute, shown.now.endMinute], [540, 590])
        XCTAssertEqual(shown.place, "SCI 1")
        XCTAssertEqual(shown.coming.count, 1)
        XCTAssertTrue(shown.coming[0].hasPrefix("From \(ClassText.date(day(10).date(in: calendar)!)): "))
        XCTAssertTrue(shown.coming[0].hasSuffix(" at \(ClassText.time(840))"), "the same room isn't said again")

        // One streak through the change, here and in the Crews: every class before and after it has the same id.
        let days = schedule.occurrences(from: calendar.date(byAdding: .day, value: -7, to: .now)!, days: 28, calendar: calendar)
        let records = days.map { occ -> VisitRecord in
            var record = VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start, scheduledEnd: occ.end)
            record.status = .verified
            return record
        }
        let summaries = SessionAdapter.summaries(records: records, schedule: schedule, memberID: "me", resolutions: [:], countTestClasses: false)
        XCTAssertEqual(Set(summaries.map(\.classID)), ["saver-bio"])
        XCTAssertEqual(Set(summaries.map(\.classLabel)), ["BIO 201"])

        // The same calendar again.
        XCTAssertEqual(try XCTUnwrap(try review().plan()), ImportReview.Plan())
    }

    func testANewRoomComesWithTheNewTimes() throws {
        TrackingEngine.shared.schedule = Schedule()
        let context = try context(), calendar = Calendar.current
        context.insert(TimetableClass(entry: entry("saver-bio", "BIO 201")))
        try context.save()
        ClassRoomStore.set("SCI 1", for: "saver-bio")
        func change(_ start: Int, from first: Int, until last: Int? = nil, room: String?) -> ImportedClass {
            var c = ImportedClass(name: "BIO 201", weekdays: Set(1...7), startMinute: start, endMinute: start + 50, room: room, recurrence: .weekly)
            c.firstDay = day(first)
            c.lastDay = last.map(day)
            return c
        }
        func importing(_ found: [ImportedClass]) throws {
            var review = ImportReview(result: TimetableImportResult(classes: TimetableImport.ordered(found)), existing: try saved(context))
            for item in review.items where !item.isSkipped { review.change(item.id) { $0.decision = .replace } }
            _ = try ImportSaver.save(try XCTUnwrap(review.plan()), in: context, push: { _ in })
        }
        func shown() throws -> ClassNowText { ClassNowText(try XCTUnwrap(try saved(context).first)) { _ in nil } }

        try importing([change(840, from: 10, room: "LAB 2")])
        XCTAssertEqual(try shown().place, "SCI 1")
        XCTAssertTrue(try shown().coming[0].hasSuffix(" · LAB 2"))
        XCTAssertEqual(ClassRoomStore.room(for: "saver-bio"), "LAB 2", "the form has what comes after")
        // The change is put off: each keeps its own room.
        try importing([change(540, from: 0, until: 14, room: nil), change(840, from: 15, room: nil)])
        XCTAssertEqual(try saved(context).first?.effectiveFrom.map { CalendarDay($0, calendar: calendar) }, day(15))
        XCTAssertEqual(try shown().place, "SCI 1")
        XCTAssertTrue(try shown().coming[0].hasSuffix(" · LAB 2"))

        // An edit of the building gives what goes on another id, not another room.
        let model = try XCTUnwrap(try context.fetch(FetchDescriptor<TimetableClass>()).first), before = model.entry
        var edited = before
        edited.placeID = "sci"
        let after = TimetableConversion.applyEdit(old: before, edited: edited, now: .now, calendar: calendar)
        model.update(from: after)
        ClassRoomStore.follow(before, to: after)
        XCTAssertEqual(try shown().place, "SCI 1")

        // Once it has changed, there is nothing to tell.
        let later = ClassNowText(after, at: calendar.date(byAdding: .day, value: 16, to: .now)!) { _ in nil }
        XCTAssertEqual([later.now.startMinute, later.coming.count], [840, 0])
        XCTAssertEqual(later.place, "LAB 2")
        XCTAssertNil(later.changesOn)
    }

    func testMarksThatDontWorkAreReported() throws {
        let context = try context()
        let bio = entry("saver-bio", "BIO 201")
        let good = ImportReview.Plan.Mark(day: day(2), classIDs: ["saver-bio"], name: "BIO 201")
        let outside = ImportReview.Plan.Mark(day: day(60), classIDs: ["saver-bio"], name: "BIO 201")
        let push: @MainActor (ModelContext) -> Void = { context in
            let entries = ((try? context.fetch(FetchDescriptor<TimetableClass>())) ?? []).map(\.entry)
            TrackingEngine.shared.schedule = TimetableConversion.schedule(entries: entries, places: [], preserving: Schedule(), calendar: .current)
        }
        let failed = try ImportSaver.save(ImportReview.Plan(inserts: [.init(entry: bio, room: "")], marks: [good, outside]), in: context, push: push)
        XCTAssertEqual(failed, [outside], "past the end of the term")
        let marked = TrackingEngine.shared.schedule.notOn?.entries ?? []
        XCTAssertEqual(marked.map { CalendarDay($0.scheduledStart, calendar: .current) }, [day(2)])
        // Marking it again is fine.
        XCTAssertEqual(try ImportSaver.save(ImportReview.Plan(marks: [good]), in: context, push: { _ in }), [])
    }
}
