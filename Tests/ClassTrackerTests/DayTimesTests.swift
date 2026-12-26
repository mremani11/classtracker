import XCTest
import SwiftData
import ClassDomain
@testable import ClassTracker

/// A class with another time on some of its days, from the form to the tracker, and how that is saved.
@MainActor
final class DayTimesTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private var suite = ""
    private var defaults: UserDefaults!
    private var savedDayTimes: Any?
    private var savedCopies: Any?
    private let copies = TimetableDayTimesStore.key + ".unreadable"

    override func setUp() async throws {
        suite = "DayTimesTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        savedDayTimes = AppGroup.defaults.object(forKey: TimetableDayTimesStore.key)
        savedCopies = AppGroup.defaults.object(forKey: copies)
        AppGroup.defaults.removeObject(forKey: TimetableDayTimesStore.key)
        AppGroup.defaults.removeObject(forKey: copies)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        AppGroup.defaults.set(savedDayTimes, forKey: TimetableDayTimesStore.key)
        AppGroup.defaults.set(savedCopies, forKey: copies)
    }

    private func date(_ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: m, day: d, hour: h, minute: min))!
    }

    private func jan(_ d: Int) -> CalendarDay { CalendarDay(year: 2027, month: 1, day: d) }
    private let friday = [6: DayTime(startMinute: 570, endMinute: 620)]

    /// Tuesdays 8:30 to 9:20; Fridays 9:30 to 10:20 with `dayTimes: friday`.
    private func bio(_ dayTimes: [Int: DayTime] = [:], recurrence: MeetingRecurrence = .weekly) -> TimetableEntry {
        TimetableEntry(id: "bio", name: "BIO 201", weekdays: [3, 6], startMinute: 510, endMinute: 560,
                       termStart: date(1, 4), termEnd: date(4, 9), recurrence: recurrence, dayTimes: dayTimes)
    }

    private func schedule(_ entry: TimetableEntry, _ old: Schedule = Schedule(), now: Date) -> Schedule {
        TimetableConversion.schedule(entries: [entry], places: [], preserving: old, calendar: calendar, now: now)
    }

    private func starts(_ entry: TimetableEntry, days: Int = 14) -> [Date] {
        schedule(entry, now: date(1, 4)).occurrences(from: date(1, 4), days: days, calendar: calendar).map(\.start)
    }

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(for: TimetableClass.self, TimetablePlace.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    // MARK: The form

    func testTypingInTwoTimes() throws {
        var d = ClassDraft(now: date(1, 4), calendar: calendar)
        d.name = "BIO 201"
        d.weekdays = [3, 6]
        d.startMinute = 510
        d.endMinute = 560
        XCTAssertEqual(try XCTUnwrap(d.entry(id: "bio", calendar: calendar)).dayTimes, [:], "the usual class is as it always was")
        d.times.setStart(570, on: 6)
        let entry = try XCTUnwrap(d.entry(id: "bio", calendar: calendar))
        XCTAssertEqual(starts(entry), [date(1, 5, 8, 30), date(1, 8, 9, 30), date(1, 12, 8, 30), date(1, 15, 9, 30)])
        XCTAssertEqual(ClassText.summary(d, calendar: calendar), "Tue at \(ClassText.time(510)) · Fri at \(ClassText.time(570))")

        // Back to the shared time: an ordinary class again.
        d.times.setStart(510, on: 6)
        XCTAssertEqual(try XCTUnwrap(d.entry(id: "bio", calendar: calendar)).dayTimes, [:])
        // Without its Friday.
        d.times.setStart(570, on: 6)
        d.weekdays = [3]
        XCTAssertEqual(try XCTUnwrap(d.entry(id: "bio", calendar: calendar)).dayTimes, [:])
    }

    func testUntickingAndTickingADayLosesNothing() throws {
        var d = ClassDraft(entry: bio(friday))
        for only in [[3], [6]] as [Set<Int>] {
            d.weekdays = only
            d.weekdays = [3, 6]
            XCTAssertEqual(try XCTUnwrap(d.entry(id: "bio", calendar: calendar)), bio(friday))
        }
        // Saved with Fridays only, their time is the class's.
        d.weekdays = [6]
        let entry = try XCTUnwrap(d.entry(id: "bio", calendar: calendar))
        XCTAssertEqual([entry.startMinute, entry.endMinute], [570, 620])
        XCTAssertEqual(entry.dayTimes, [:])
    }

    func testExactDaysKeepTheTimeOfTheOtherDays() throws {
        var d = ClassDraft(entry: bio(friday))
        d.howOften = .exactDays
        d.dates = [jan(8), jan(15)]
        let fridays = try XCTUnwrap(d.entry(id: "bio", calendar: calendar))
        XCTAssertEqual(starts(fridays), [date(1, 8, 9, 30), date(1, 15, 9, 30)])
        // Opened again, and back to every week.
        var again = ClassDraft(entry: fridays)
        again.howOften = .weekly
        XCTAssertEqual(try XCTUnwrap(again.entry(id: "bio", calendar: calendar)), bio(friday))
        // A shared time that was never known doesn't stand in the way.
        d.endMinute = nil
        XCTAssertNil(d.problem(calendar: calendar))
        XCTAssertEqual(try XCTUnwrap(d.entry(id: "bio", calendar: calendar)).startMinute, 570)
    }

    func testADayWithAWrongTimeIsNamed() {
        var d = ClassDraft(entry: bio(friday))
        XCTAssertNil(d.problem(calendar: calendar))
        d.times.setEnd(560, on: 6)
        XCTAssertTrue(d.problem(calendar: calendar)?.contains(ClassText.weekday(6)) ?? false)
    }

    func testASavedClassOpensUnchanged() throws {
        for entry in [bio(), bio(friday), bio(friday, recurrence: .everyTwoWeeks(anchor: jan(5)))] {
            let again = try XCTUnwrap(ClassDraft(entry: entry).entry(id: "bio", now: date(1, 4), calendar: calendar))
            XCTAssertEqual(again, entry)
            XCTAssertEqual(TimetableConversion.applyEdit(old: entry, edited: again, now: date(2, 1), calendar: calendar), entry)
        }
    }

    // MARK: Everything that follows from it

    func testEveryTwoWeeksAndExactDaysUseEachDaysTime() {
        XCTAssertEqual(starts(bio(friday, recurrence: .everyTwoWeeks(anchor: jan(5))), days: 21),
                       [date(1, 5, 8, 30), date(1, 8, 9, 30), date(1, 19, 8, 30), date(1, 22, 9, 30)])
        XCTAssertEqual(starts(bio(friday, recurrence: .exactDates([jan(8), jan(12), jan(13)]))),
                       [date(1, 8, 9, 30), date(1, 12, 8, 30), date(1, 13, 8, 30)], "a day it's never on has the shared time")
    }

    func testPastClassesKeepTheirTimes() {
        // On Wednesday 20 January Friday moves to 11:00.
        let old = bio(friday)
        var edited = old
        edited.dayTimes = [6: DayTime(startMinute: 660, endMinute: 710)]
        let new = TimetableConversion.applyEdit(old: old, edited: edited, now: date(1, 20, 12), calendar: calendar)
        XCTAssertEqual(new.revision, 1)
        let before = schedule(old, now: date(1, 20)), after = schedule(new, now: date(1, 20))
        for day in [date(1, 5), date(1, 8), date(1, 15), date(1, 19)] {
            let was = before.occurrences(on: day, calendar: calendar), now = after.occurrences(on: day, calendar: calendar)
            XCTAssertEqual(was.count, 1)
            XCTAssertEqual(now.map(\.id), was.map(\.id))
            XCTAssertEqual(now.map(\.start), was.map(\.start))
        }
        XCTAssertEqual(after.occurrences(on: date(1, 22), calendar: calendar).map(\.start), [date(1, 22, 11)])
        XCTAssertEqual(after.occurrences(on: date(1, 26), calendar: calendar).map(\.start), [date(1, 26, 8, 30)])
    }

    func testAnotherRoomIsNotAnotherClass() {
        var edited = bio(friday)
        edited.dayTimes[6]?.room = "LAB 2"
        XCTAssertEqual(TimetableConversion.applyEdit(old: bio(friday), edited: edited, now: date(2, 1), calendar: calendar).revision, 0)
        XCTAssertEqual(ClassText.rooms("SCI 1", edited.dayTimes), "SCI 1 · \(ClassText.shortWeekday(6)) in LAB 2")
        XCTAssertEqual(ClassText.rooms(nil, edited.dayTimes), "\(ClassText.shortWeekday(6)) in LAB 2")
        XCTAssertEqual(ClassText.rooms(nil, [:]), "No place")
    }

    func testAnEditOnTheDayLooksAtThatDaysTime() {
        // Friday 8 January, 9:00: Tuesday's time has passed, Friday's class is still to come.
        XCTAssertEqual(TimetableConversion.cutoverDay(bio(friday), now: date(1, 8, 9), calendar: calendar), date(1, 8))
        XCTAssertEqual(TimetableConversion.cutoverDay(bio(friday), now: date(1, 8, 9, 25), calendar: calendar), date(1, 9))
    }

    func testNotOnFollowsTheDaysNewTime() throws {
        let now = date(1, 6)
        var marked = schedule(bio(), now: now)
        try marked.markNotOn(try XCTUnwrap(marked.occurrences(on: date(1, 8), calendar: calendar).first), at: now)
        let edited = TimetableConversion.applyEdit(old: bio(), edited: bio(friday), now: now, calendar: calendar)
        let after = schedule(edited, marked, now: now)
        XCTAssertEqual(after.notOn?.entries.map(\.scheduledStart), [date(1, 8, 9, 30)])
        XCTAssertEqual(after.occurrences(on: date(1, 8), calendar: calendar), [])
    }

    // MARK: Saving

    private func row(_ revision: Int = 0, _ days: [Int] = [3, 6]) -> TimetableDayTimesStore.Row {
        .init(revision: revision, weekdays: days, startMinute: 510, endMinute: 560)
    }

    func testATimetableFromBeforeThisReadsAsItDid() throws {
        XCTAssertFalse(TimetableDayTimesStore.isUnreadable(defaults))
        XCTAssertEqual(TimetableDayTimesStore.days(for: "bio", row: row(), defaults: defaults), [:])
        let context = try context()
        context.insert(TimetableClass(entry: bio()))
        try context.save()
        let read = try XCTUnwrap(context.fetch(FetchDescriptor<TimetableClass>()).first).entry
        XCTAssertEqual(read, bio())
        XCTAssertEqual(TimetableConversion.currentMeetings(read, calendar: calendar).map(\.id), ["bio#r0#d3", "bio#r0#d6"])
        XCTAssertNil(AppGroup.defaults.object(forKey: TimetableDayTimesStore.key), "nothing is written for a class with one time")
    }

    func testTheTimesAreSavedWithTheClass() throws {
        let context = try context()
        let model = TimetableClass(entry: bio(friday))
        context.insert(model)
        try context.save()
        XCTAssertEqual(model.entry, bio(friday))
        model.update(from: bio())
        XCTAssertEqual(model.entry, bio(), "one time for all days again")
        XCTAssertNil(AppGroup.defaults.object(forKey: TimetableDayTimesStore.key))
    }

    /// The app can die between the two saves: whichever row is on disk finds its own times.
    func testAnInterruptedSaveNeverMixesTimes() {
        let other = [6: DayTime(startMinute: 660, endMinute: 710)]
        TimetableDayTimesStore.set(friday, for: "bio", row: row(0), defaults: defaults)
        TimetableDayTimesStore.set(other, for: "bio", row: row(1), defaults: defaults)
        XCTAssertEqual(TimetableDayTimesStore.days(for: "bio", row: row(0), defaults: defaults), friday, "the row was not saved")
        XCTAssertEqual(TimetableDayTimesStore.days(for: "bio", row: row(1), defaults: defaults), other, "the row was saved")
        TimetableDayTimesStore.keepOnly(["bio": row(1)], defaults: defaults)
        XCTAssertEqual(TimetableDayTimesStore.days(for: "bio", row: row(0), defaults: defaults), [:])
        XCTAssertEqual(TimetableDayTimesStore.days(for: "bio", row: row(1), defaults: defaults), other)
    }

    func testTimesOfDaysAndClassesThatAreGoneGo() {
        TimetableDayTimesStore.set(friday, for: "bio", row: row(), defaults: defaults)
        TimetableDayTimesStore.set(friday, for: "gone", row: row(), defaults: defaults)
        XCTAssertEqual(TimetableDayTimesStore.days(for: "bio", row: row(), defaults: defaults), friday, "the other one does no harm")
        // Friday was taken out of the class: another row, without days of its own.
        TimetableDayTimesStore.set([:], for: "bio", row: row(1, [3]), defaults: defaults)
        XCTAssertEqual(TimetableDayTimesStore.days(for: "bio", row: row(1, [3]), defaults: defaults), [:])
        TimetableDayTimesStore.keepOnly(["bio": row(1, [3])], defaults: defaults)
        XCTAssertNil(defaults.object(forKey: TimetableDayTimesStore.key))
    }

    func testDeletingAClassClearsItsTimes() throws {
        let before = TrackingEngine.shared.schedule
        defer { TrackingEngine.shared.schedule = before }
        let context = try context()
        let model = TimetableClass(entry: bio(friday))
        context.insert(model)
        TimetableSync.push(context)
        XCTAssertEqual(TimetableDayTimesStore.all()?.keys.sorted(), ["bio"])
        XCTAssertEqual(TrackingEngine.shared.schedule.meetings.filter { !$0.isTest }.map(\.startMinute), [510, 570])
        context.delete(model)
        TimetableSync.push(context)
        XCTAssertEqual(TimetableDayTimesStore.all(), [:])
    }

    func testAFailedSaveKeepsBothUntilTheNextOne() throws {
        struct NoSpace: Error {}
        let before = TrackingEngine.shared.schedule
        defer { TrackingEngine.shared.schedule = before }
        let context = try context()
        let model = TimetableClass(entry: bio(friday))
        context.insert(model)
        TimetableSync.push(context)
        var edited = bio([6: DayTime(startMinute: 660, endMinute: 710)])
        edited.revision = 1
        model.update(from: edited)
        TimetableSync.push(context, save: { _ in throw NoSpace() })
        // On disk it's still the old row: opened again, it finds the old times.
        XCTAssertEqual(TimetableDayTimesStore.days(for: "bio", row: row(0)), friday)
        XCTAssertEqual(TimetableDayTimesStore.days(for: "bio", row: row(1)), edited.dayTimes)
        TimetableSync.push(context)
        XCTAssertEqual(TimetableDayTimesStore.all()?["bio"]?.map(\.row), [row(1)])
    }

    func testDeletingAClassWithAPastKeepsItsPastTimes() throws {
        let before = TrackingEngine.shared.schedule
        defer { TrackingEngine.shared.schedule = before }
        let context = try context()
        let model = TimetableClass(entry: bio(friday))
        context.insert(model)
        TimetableSync.push(context)
        model.update(from: try XCTUnwrap(TimetableConversion.archive(model.entry, today: date(1, 20), calendar: calendar)))
        TimetableSync.push(context)
        XCTAssertEqual(TimetableDayTimesStore.all(), [:])
        let after = TimetableConversion.schedule(entries: [model.entry], places: [], preserving: Schedule(), calendar: calendar, now: date(1, 20))
        XCTAssertEqual(after.occurrences(from: date(1, 4), days: 60, calendar: calendar).map(\.start),
                       [date(1, 5, 8, 30), date(1, 8, 9, 30), date(1, 12, 8, 30), date(1, 15, 9, 30), date(1, 19, 8, 30)])
    }

    /// The ids of past classes and of today's are those of the current meetings, so their times must come back
    /// as they were: with another time, a class with a photo would turn into one without.
    func testBringingTheTimesBackChangesNoClass() throws {
        let before = TrackingEngine.shared.schedule
        defer { TrackingEngine.shared.schedule = before }
        TrackingEngine.shared.schedule = Schedule()
        let container = try ModelContainer(for: TimetableClass.self, TimetablePlace.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        // Every day since a week ago, and today at another time than the rest: photographed, no result yet.
        let phone = Calendar.current, now = Date()
        let today = phone.component(.weekday, from: now)
        let entry = TimetableEntry(id: "bio", name: "BIO 201", weekdays: Array(1...7), startMinute: 510, endMinute: 560,
                                   termStart: phone.date(byAdding: .day, value: -7, to: phone.startOfDay(for: now))!,
                                   termEnd: phone.date(byAdding: .day, value: 60, to: phone.startOfDay(for: now))!,
                                   dayTimes: [today: DayTime(startMinute: 700, endMinute: 760, room: "LAB 2")])
        context.insert(TimetableClass(entry: entry))
        context.insert(TimetableClass(entry: TimetableEntry(id: "chem", name: "CHEM 110", weekdays: [2], startMinute: 600, endMinute: 650,
                                                            termStart: entry.termStart, termEnd: entry.termEnd)))
        TimetableSync.push(context)
        let schedule = TrackingEngine.shared.schedule
        let snapped = try XCTUnwrap(schedule.occurrences(on: now, calendar: phone).first { $0.meeting.className == "BIO 201" })
        XCTAssertEqual(snapped.meeting.startMinute, 700)

        AppGroup.defaults.set(Data("not json".utf8), forKey: TimetableDayTimesStore.key)
        let store = TimetableStore(open: { container })
        XCTAssertTrue(store.cannotReadDayTimes)
        XCTAssertTrue(store.restoreDayTimes(from: schedule))
        XCTAssertFalse(store.cannotReadDayTimes)
        XCTAssertEqual(AppGroup.defaults.array(forKey: copies) as? [Data], [Data("not json".utf8)], "a copy is kept")
        XCTAssertEqual(TimetableDayTimesStore.all()?.keys.sorted(), ["bio"])

        // The next save gives the tracker the same meetings: ids, times, past and today.
        TimetableSync.push(context)
        XCTAssertEqual(TrackingEngine.shared.schedule.meetings, schedule.meetings)
        XCTAssertEqual(TrackingEngine.shared.schedule.occurrence(id: snapped.id), snapped)
        let week = try XCTUnwrap(phone.date(byAdding: .day, value: -7, to: now))
        XCTAssertEqual(TrackingEngine.shared.schedule.occurrences(from: week, days: 8), schedule.occurrences(from: week, days: 8))
    }

    /// The class was changed and the tracker never got it: nobody knows the times of its days any more.
    func testATimeThatIsNowhereIsNamed() throws {
        let known = schedule(bio(friday), now: date(1, 4))
        var changed = bio(friday)
        changed.revision = 1
        var chem = bio()
        (chem.id, chem.name) = ("chem", "CHEM 110")
        let both = TimetableConversion.schedule(entries: [bio(friday), chem], places: [], preserving: Schedule(), calendar: calendar, now: date(1, 4))
        XCTAssertEqual(TimetableConversion.unknownTimes([bio(friday)], in: known, calendar: calendar), [])
        XCTAssertEqual(TimetableConversion.unknownTimes([changed, chem], in: both, calendar: calendar).map(\.name), ["BIO 201"])
        var moreDays = bio(friday)
        moreDays.weekdays = [2, 3, 6]
        XCTAssertEqual(TimetableConversion.unknownTimes([moreDays], in: known, calendar: calendar).map(\.name), ["BIO 201"], "one day is enough")
        var gone = changed
        gone.archivedAt = date(1, 4)
        XCTAssertEqual(TimetableConversion.unknownTimes([gone], in: known, calendar: calendar), [], "deleted: nothing to check")

        XCTAssertTrue(DayTimesText.unreadable([]).contains("Your reminders and results still use the right ones."))
        let text = DayTimesText.unreadable(["BIO 201"])
        XCTAssertFalse(text.contains("Your reminders and results still use the right ones."), "that wouldn't be true")
        XCTAssertTrue(text.contains("BIO 201"))
        XCTAssertEqual(DayTimesText.notFound(["BIO 201"]), "We couldn’t find the times of BIO 201. Check them.")
    }

    func testBringingBackSaysWhichTimesWereNotFound() throws {
        let container = try ModelContainer(for: TimetableClass.self, TimetablePlace.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.insert(TimetableClass(entry: bio(friday)))
        try container.mainContext.save()
        for (tracker, names) in [(schedule(bio(friday), now: date(1, 4)), []), (Schedule(), ["BIO 201"])] as [(Schedule, [String])] {
            AppGroup.defaults.set(Data("not json".utf8), forKey: TimetableDayTimesStore.key)
            let store = TimetableStore(open: { container })
            XCTAssertEqual(store.namesWithoutTimes(in: tracker), names)
            XCTAssertTrue(store.restoreDayTimes(from: tracker))
            XCTAssertEqual(store.timesNotFound, names)
            XCTAssertFalse(store.cannotReadDayTimes)
        }
    }

    /// A class's earlier meetings can't be read: they're those the tracker has, and nothing is saved over them.
    func testEarlierMeetingsThatCannotBeReadAreNotTakenForNone() throws {
        let before = TrackingEngine.shared.schedule, copies = TimetableClass.retiredCopiesKey + ".unreadable"
        defer {
            TrackingEngine.shared.schedule = before
            AppGroup.defaults.removeObject(forKey: copies)
        }
        var later = bio()
        later.startMinute = 600
        later.endMinute = 650
        let entry = TimetableConversion.applyEdit(old: bio(), edited: later, now: date(1, 12, 7), calendar: calendar, startingOn: date(2, 1))
        TrackingEngine.shared.schedule = schedule(entry, now: date(1, 12, 7))
        let context = try context(), model = TimetableClass(entry: entry)
        context.insert(model)
        model.retiredMeetingsData = Data("not json".utf8)
        XCTAssertEqual(model.entry, entry)
        XCTAssertNil(AppGroup.defaults.array(forKey: copies), "reading changes nothing")

        var renamed = model.entry
        renamed.name = "Biology"
        model.update(from: TimetableConversion.applyEdit(old: model.entry, edited: renamed, now: date(1, 12, 7), calendar: calendar))
        XCTAssertEqual(model.entry.retired.map(\.id), entry.retired.map(\.id))
        XCTAssertEqual(AppGroup.defaults.array(forKey: copies) as? [Data], [Data("not json".utf8)])

        // The tracker's copy can't be read either: nothing is saved at all.
        let tracked = AppGroup.defaults.data(forKey: "schedule.v1"), trackerCopies = AppGroup.defaults.object(forKey: "schedule.v1.unreadable")
        defer {
            AppGroup.defaults.set(tracked, forKey: "schedule.v1")
            AppGroup.defaults.set(trackerCopies, forKey: "schedule.v1.unreadable")
        }
        model.retiredMeetingsData = Data("not json".utf8)
        XCTAssertFalse(model.hasUnreadablePast)
        AppGroup.defaults.set(Data("?".utf8), forKey: "schedule.v1")
        XCTAssertTrue(model.hasUnreadablePast)
        try context.save()
        XCTAssertThrowsError(try ImportSaver.save(ImportReview.Plan(updates: [.init(entry: later, room: "")]), in: context, push: { _ in }))
        XCTAssertFalse(TimetableSync.push(context))
        XCTAssertEqual(model.retiredMeetingsData, Data("not json".utf8))
        XCTAssertEqual(AppGroup.defaults.data(forKey: "schedule.v1"), Data("?".utf8))
    }

    func testTimesThatCannotBeReadAreNotTakenForNone() throws {
        let before = TrackingEngine.shared.schedule
        defer { TrackingEngine.shared.schedule = before }
        let context = try context()
        context.insert(TimetableClass(entry: bio(friday)))
        TimetableSync.push(context)
        let meetings = TrackingEngine.shared.schedule.meetings

        let damaged = Data("not json".utf8)
        AppGroup.defaults.set(damaged, forKey: TimetableDayTimesStore.key)
        TimetableSync.push(context)
        XCTAssertEqual(TrackingEngine.shared.schedule.meetings, meetings, "the tracker keeps the right times")
        TimetableDayTimesStore.set(friday, for: "chem", row: row())
        TimetableDayTimesStore.keepOnly([:])
        XCTAssertEqual(AppGroup.defaults.data(forKey: TimetableDayTimesStore.key), damaged, "not written over")
        XCTAssertEqual(AppGroup.defaults.array(forKey: copies) as? [Data], [damaged], "and a copy is kept")

        // The screens say so. Without the timetable itself there is nothing to bring back.
        let locked = TimetableStore(open: { throw CocoaError(.fileReadNoPermission) })
        XCTAssertTrue(locked.cannotReadDayTimes)
        XCTAssertFalse(locked.restoreDayTimes(from: TrackingEngine.shared.schedule))
        XCTAssertEqual(AppGroup.defaults.data(forKey: TimetableDayTimesStore.key), damaged)
    }
}
