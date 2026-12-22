import XCTest
import UIKit
import EventKit
import ClassDomain
@testable import ClassTracker

/// Stage 7, the app's side: a draft becomes a timetable entry with the right classes, an import never
/// touches what's there without being told to, and Apple's text recognition feeds the parser.
final class TimetableImportTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func jan(_ d: Int) -> CalendarDay { CalendarDay(year: 2027, month: 1, day: d) }
    private var now: Date { date(2027, 1, 4, 12) }   // a Monday

    /// The days a saved entry has class on.
    private func classDays(_ entry: TimetableEntry, from: Date? = nil, days: Int = 60) -> [CalendarDay] {
        let schedule = TimetableConversion.schedule(entries: [entry], places: [], preserving: Schedule(), calendar: calendar, now: now)
        return schedule.occurrences(from: from ?? now, days: days, calendar: calendar).map { CalendarDay($0.start, calendar: calendar) }
    }

    private func draft(_ name: String = "BIO lab", _ weekdays: Set<Int> = [5]) -> ClassDraft {
        var d = ClassDraft(now: now, calendar: calendar)
        d.name = name
        d.weekdays = weekdays
        d.startMinute = 870
        d.endMinute = 990
        return d
    }

    private func found(_ classes: [ImportedClass]) -> TimetableImportResult {
        TimetableImportResult(classes: TimetableImport.ordered(classes))
    }

    private func bio(_ days: Set<Int> = [2, 4], _ start: Int = 540, end: Int? = 590, recurrence: MeetingRecurrence? = .weekly) -> ImportedClass {
        ImportedClass(name: "BIO 201", weekdays: days, startMinute: start, endMinute: end, recurrence: recurrence)
    }

    private func existing(_ days: [Int] = [2, 4], start: Int = 540, place: String = "sci") -> TimetableEntry {
        TimetableEntry(id: "bio", name: "Bio 201", placeID: place, weekdays: days, startMinute: start, endMinute: start + 50,
                       termStart: date(2026, 9, 1), termEnd: date(2027, 4, 9))
    }

    // MARK: Drafts

    func testEveryTwoWeeksGivesTheRightDays() throws {
        var d = draft()
        d.howOften = .everyTwoWeeks
        XCTAssertEqual(d.twoWeekChoices(now: now, calendar: calendar), [jan(7), jan(14)])
        XCTAssertEqual(d.nextTwoWeekDay(now: now, calendar: calendar), jan(7), "the first one coming up unless told otherwise")
        d.anchor = jan(14)
        XCTAssertEqual(d.nextTwoWeekDay(now: now, calendar: calendar), jan(14))
        let entry = try XCTUnwrap(d.entry(id: "lab", now: now, calendar: calendar))
        XCTAssertEqual(classDays(entry, days: 40), [jan(14), jan(28), CalendarDay(year: 2027, month: 2, day: 11)])
    }

    func testExactDaysWidenTheTerm() throws {
        var d = draft()
        d.termEnd = date(2027, 1, 20)
        d.howOften = .exactDays
        XCTAssertNotNil(d.problem(calendar: calendar), "no day picked")
        let late = CalendarDay(year: 2027, month: 6, day: 3)
        d.dates = [jan(7), jan(21), late]
        let entry = try XCTUnwrap(d.entry(id: "lab", now: now, calendar: calendar))
        XCTAssertEqual(classDays(entry, days: 200), [jan(7), jan(21), late])
        XCTAssertEqual(entry.weekdays, [5], "the timetable's weekday is kept")
    }

    func testAnExistingClassKeepsItsRhythmAndHasNoPlace() throws {
        var entry = existing([5], place: ClassMeeting.noPlaceID)
        entry.recurrence = .everyTwoWeeks(anchor: jan(7))
        let again = try XCTUnwrap(ClassDraft(entry: entry).entry(id: "bio", now: now, calendar: calendar))
        XCTAssertEqual(again, entry, "saving without a change changes nothing")
        XCTAssertFalse(again.hasPlace)
        XCTAssertEqual(TimetableConversion.applyEdit(old: entry, edited: again, now: now, calendar: calendar).revision, 0)
    }

    func testProblemsAreNamed() {
        var d = draft("")
        XCTAssertEqual(d.problem(calendar: calendar), "Give the class a name.")
        d.name = "BIO"
        d.endMinute = nil
        XCTAssertEqual(d.problem(calendar: calendar), "Set when it ends.")
        d.endMinute = 800
        XCTAssertNotNil(d.problem(calendar: calendar))
        d.endMinute = 990
        XCTAssertNil(d.problem(calendar: calendar))
        d.howOften = nil
        XCTAssertEqual(d.problem(calendar: calendar), "Choose how often it is.")
    }

    // MARK: The check screen

    func testNewClassesAreSavedWithTheChosenTerm() throws {
        var review = ImportReview(result: found([bio()]), existing: [], now: now, calendar: calendar)
        review.termEnd = date(2027, 5, 1)
        let plan = try XCTUnwrap(review.plan(makeID: { "new" }))
        XCTAssertEqual(plan.updates, [])
        XCTAssertEqual(plan.inserts.map(\.entry.id), ["new"])
        XCTAssertEqual(plan.inserts[0].entry.termEnd, date(2027, 5, 1))
        XCTAssertFalse(plan.inserts[0].entry.hasPlace)
    }

    func testTheTermFollowsTheClassesThatAreThere() {
        XCTAssertEqual(ImportReview(result: found([bio()]), existing: [existing()], now: now, calendar: calendar).termEnd, date(2027, 4, 9))
    }

    func testADuplicateIsNotAddedAgain() throws {
        let review = ImportReview(result: found([bio()]), existing: [existing()], now: now, calendar: calendar)
        XCTAssertTrue(review.items[0].isSkipped)
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())
    }

    func testAChangedClassNeedsAnAnswer() throws {
        var review = ImportReview(result: found([bio([2, 4], 600, end: 650)]), existing: [existing()], now: now, calendar: calendar)
        XCTAssertNil(review.plan(), "never replaced without asking")

        review.items[0].decision = .skip
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())

        review.items[0].decision = .keepBoth
        XCTAssertEqual(try XCTUnwrap(review.plan(makeID: { "new" })).inserts.map(\.entry.id), ["new"])

        review.items[0].decision = .replace
        let plan = try XCTUnwrap(review.plan())
        XCTAssertEqual(plan.inserts, [])
        XCTAssertEqual(plan.updates.map(\.entry.id), ["bio"])
        XCTAssertEqual(plan.updates[0].entry.placeID, "sci", "it keeps its building")
        XCTAssertEqual(plan.updates[0].entry.termStart, date(2026, 9, 1))
        // Past classes keep the old time.
        let updated = TimetableConversion.applyEdit(old: existing(), edited: plan.updates[0].entry, now: now, calendar: calendar)
        XCTAssertEqual(updated.retired.count, 2)
        XCTAssertEqual(updated.startMinute, 600)
    }

    func testASecondMeetingOfAKnownClassIsNew() {
        let review = ImportReview(result: found([bio(), bio([5], 870, end: 990)]), existing: [existing()], now: now, calendar: calendar)
        XCTAssertEqual(review.items.map(\.match), [.duplicate(existingID: "bio"), .new])
        XCTAssertEqual(review.plan()?.inserts.count, 1)
    }

    func testMissingThingsBlockSaving() throws {
        var review = ImportReview(result: found([bio(end: nil), ImportedClass(name: "BIO lab", weekdays: [5], startMinute: 870, endMinute: nil,
                                                                             recurrence: nil)]), existing: [], now: now, calendar: calendar)
        XCTAssertNil(review.plan())
        XCTAssertEqual(review.withoutEnd.count, 2)
        review.setLength(50)
        XCTAssertEqual(review.items.map(\.draft.endMinute), [590, 920])
        XCTAssertEqual(review.firstProblem, "BIO lab: choose how often it is.")
        review.items[1].draft.howOften = .everyTwoWeeks
        let plan = try XCTUnwrap(review.plan())
        XCTAssertEqual(classDays(plan.inserts[1].entry, days: 20), [jan(7), jan(21)])
    }

    func testEditingClearsTheNotes() {
        var c = bio()
        c.notes = [.hardToRead]
        var review = ImportReview(result: found([c]), existing: [], now: now, calendar: calendar)
        XCTAssertEqual(review.items[0].notes, [.hardToRead])
        review.update(review.items[0].id, to: review.items[0].draft)
        XCTAssertEqual(review.items[0].notes, [])
        review.remove(review.items[0].id)
        XCTAssertTrue(review.items.isEmpty)
    }

    func testDaysOffFollowTheSwitch() throws {
        var c = bio()
        c.daysOff = [jan(1), jan(18)]
        var review = ImportReview(result: found([c]), existing: [], now: now, calendar: calendar)
        XCTAssertEqual(review.items[0].daysOff, [jan(18)], "not in the past")
        XCTAssertEqual(try XCTUnwrap(review.plan()).inserts[0].daysOff, [jan(18)])
        review.items[0].marksDaysOff = false
        XCTAssertEqual(try XCTUnwrap(review.plan()).inserts[0].daysOff, [])
    }

    func testTheCalendarsOwnEndIsUsed() throws {
        var c = bio()
        c.lastDay = CalendarDay(year: 2027, month: 3, day: 26)
        let review = ImportReview(result: found([c]), existing: [], now: now, calendar: calendar)
        XCTAssertEqual(try XCTUnwrap(review.plan()).inserts[0].entry.termEnd, date(2027, 3, 26))
    }

    // MARK: Next classes

    func testNextClassesIncludeTheOnesThatAreOff() throws {
        var schedule = TimetableConversion.schedule(entries: [existing()], places: [], preserving: Schedule(), calendar: calendar, now: now)
        let next = NextClasses.upcoming("bio", in: schedule, limit: 3, now: now, calendar: calendar)
        XCTAssertEqual(next.map { CalendarDay($0.start, calendar: calendar) }, [jan(6), jan(11), jan(13)], "today's is over")
        try schedule.markNotOn(next[0], at: now)
        XCTAssertEqual(NextClasses.upcoming("bio", in: schedule, limit: 3, now: now, calendar: calendar), next)
        XCTAssertEqual(NextClasses.upcoming("chem", in: schedule, limit: 3, now: now, calendar: calendar), [])
    }

    // MARK: Rooms and calendars

    func testRoomsAreKeptBesideTheTimetable() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TimetableImportTests"))
        defaults.removePersistentDomain(forName: "TimetableImportTests")
        XCTAssertEqual(ClassRoomStore.room(for: "bio", defaults: defaults), "")
        ClassRoomStore.set(" SCI 101 ", for: "bio", defaults: defaults)
        XCTAssertEqual(ClassRoomStore.room(for: "bio", defaults: defaults), "SCI 101")
        ClassRoomStore.set("", for: "bio", defaults: defaults)
        XCTAssertEqual(ClassRoomStore.room(for: "bio", defaults: defaults), "")
    }

    func testCalendarRules() {
        XCTAssertEqual(CalendarReader.rule(.weekly, interval: 2), .weekly(2))
        XCTAssertEqual(CalendarReader.rule(.daily, interval: 1), .weekly(1))
        XCTAssertEqual(CalendarReader.rule(.daily, interval: 14), .weekly(2))
        XCTAssertEqual(CalendarReader.rule(.daily, interval: 2), .other)
        XCTAssertEqual(CalendarReader.rule(.monthly, interval: 1), .other)
    }

    func testTheCalendarQuestionIsExplained() {
        let text = Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") as? String
        XCTAssertFalse((text ?? "").isEmpty, "without it iOS closes the app when it asks")
    }

    // MARK: Reading a picture with Vision

    /// Draws text at points, like a screenshot at 3x.
    private func picture(_ size: CGSize, _ texts: [(String, CGFloat, CGFloat)]) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (text, x, y) in texts {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.black,
                ])
            }
        }
    }

    /// Text recognition isn't available on every simulator: then there is nothing to check here.
    private func read(_ data: Data) async throws -> TimetableImportResult {
        let result: TimetableImportResult
        do {
            if try ScreenshotReader.lines(in: data).isEmpty { throw XCTSkip("Vision found no text on this simulator") }
            result = try await ScreenshotReader.classes(in: data)
        } catch let skip as XCTSkip {
            throw skip
        } catch {
            throw XCTSkip("Vision doesn't run on this simulator: \(error)")
        }
        return result
    }

    func testAScreenshotOfAWeekBecomesClasses() async throws {
        var texts: [(String, CGFloat, CGFloat)] = []
        for (i, day) in ["Mon", "Tue", "Wed", "Thu", "Fri"].enumerated() { texts.append((day, 70 + CGFloat(i) * 130, 40)) }
        for column in [0, 2] {
            let x = 70 + CGFloat(column) * 130
            texts += [("BIO 201", x, 90), ("9:00 AM - 9:50 AM", x, 108)]
        }
        for column in [1, 3] {
            let x = 70 + CGFloat(column) * 130
            texts += [("CHEM 110", x, 190), ("11:00 AM - 12:15 PM", x, 208)]
        }
        let r = try await read(picture(CGSize(width: 740, height: 300), texts))
        XCTAssertEqual(r.classes.map(\.name), ["BIO 201", "CHEM 110"])
        XCTAssertEqual(r.classes.map(\.weekdays), [[2, 4], [3, 5]])
        XCTAssertEqual(r.classes.map(\.startMinute), [540, 660])
        XCTAssertEqual(r.classes.map(\.endMinute), [590, 735])
    }

    func testAScreenshotOfAListBecomesClasses() async throws {
        let r = try await read(picture(CGSize(width: 390, height: 260), [
            ("BIO 201", 20, 30), ("Mon, Wed, Fri", 20, 50), ("9:00 AM - 9:50 AM", 20, 70),
            ("BIO 201 Lab", 20, 130), ("Thu", 20, 150), ("2:30 PM - 4:30 PM", 20, 170),
        ]))
        XCTAssertEqual(r.classes.map(\.name), ["BIO 201", "BIO 201 lab"])
        XCTAssertEqual(r.classes.map(\.weekdays), [[2, 4, 6], [5]])
        XCTAssertEqual(r.classes.map(\.startMinute), [540, 870])
        XCTAssertNil(r.classes.last?.recurrence, "labs are asked about")
    }

    func testAPictureWithoutTextOrThatIsNoPicture() async {
        do {
            _ = try await ScreenshotReader.classes(in: Data("hello".utf8))
            XCTFail("that isn't a picture")
        } catch {}
    }
}
