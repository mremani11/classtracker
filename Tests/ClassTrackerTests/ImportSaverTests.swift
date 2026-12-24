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
        for id in ["saver-bio", "saver-lab"] { ClassRoomStore.set("", for: id) }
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
