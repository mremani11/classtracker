import XCTest
import UIKit
import EventKit
import ClassDomain
@testable import ClassTracker

/// Stage 7, the app's side: a draft becomes a timetable entry with the right classes, and Apple's text
/// recognition feeds the parser. The check screen is in `ImportReviewTests`, saving in `ImportSaverTests`.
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

    func testNextOneIsOnFollowsTheFirstDayAndTheClock() {
        var d = draft("BIO lab", [2])
        d.howOften = .everyTwoWeeks
        d.startMinute = 540
        d.endMinute = 590
        XCTAssertEqual(d.twoWeekChoices(now: now, calendar: calendar), [jan(11), jan(18)], "it's Monday noon: today's is over")
        XCTAssertEqual(d.nextTwoWeekDay(now: now, calendar: calendar), jan(11))
        d.endMinute = 750
        XCTAssertEqual(d.twoWeekChoices(now: now, calendar: calendar), [jan(4), jan(11)], "still going on")
        d.termStart = date(2027, 1, 13)
        XCTAssertEqual(d.twoWeekChoices(now: now, calendar: calendar), [jan(18), jan(25)])
        d.anchor = jan(11)
        XCTAssertEqual(d.nextTwoWeekDay(now: now, calendar: calendar), jan(25))
    }

    func testDeletingSaysWhatHappensToTheHistory() {
        XCTAssertTrue(DeleteText.message(existing(), today: now, calendar: calendar).contains("stay in your history"))
        var new = existing()
        new.termStart = date(2027, 1, 11)
        XCTAssertFalse(DeleteText.message(new, today: now, calendar: calendar).contains("history"))
    }

    func testSummariesShowTheEnd() {
        let d = draft()
        XCTAssertEqual(ClassText.summary(d, showsEnd: true), "Thu, \(ClassText.time(870)) to \(ClassText.time(990))")
        XCTAssertEqual(ClassText.summary(d), "Thu at \(ClassText.time(870))")
        var open = d
        open.endMinute = nil
        XCTAssertTrue(ClassText.summary(open, showsEnd: true).hasSuffix("no end yet"))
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

    func testNobodyThinksTheyChangeThisWeek() throws {
        let day = Calendar.current.date(byAdding: .day, value: 10, to: .now)!, from = ClassText.date(day)
        for text in [LaterChangeText.aboveForm(day), LaterChangeText.belowForm(day), LaterChangeText.saved("BIO 201", day)] {
            XCTAssertTrue(text.contains(from), text)
        }
        XCTAssertTrue(LaterChangeText.aboveForm(day).contains("Your classes before that day don’t change."))
    }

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
        XCTAssertTrue((text ?? "").contains("shown to your Crews"), "it says what happens with what you save")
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

    func testThePictureForTheCheckScreen() throws {
        let small = try XCTUnwrap(ScreenshotPicture.image(from: picture(CGSize(width: 300, height: 200), [("BIO 201", 20, 30)])))
        XCTAssertEqual([small.size.width, small.size.height], [900, 600], "as sharp as it was")
        let large = try XCTUnwrap(ScreenshotPicture.image(from: picture(CGSize(width: 2000, height: 1000), [])))
        XCTAssertEqual(large.size.width, 4096, accuracy: 1)
        XCTAssertNil(ScreenshotPicture.image(from: Data("hello".utf8)))
    }

    func testAnEventShowsItsOwnTitleAndTheNameItIsSavedUnder() {
        func event(_ title: String, _ day: Int) -> CalendarEvent {
            let start = date(2027, 1, day, 9)
            return CalendarEvent(title: title, start: start, end: start.addingTimeInterval(3000), rule: .weekly(1))
        }
        func find(_ events: [CalendarEvent]) -> [CalendarCandidate] {
            CalendarRepetition.candidates(events, in: DateInterval(start: date(2027, 1, 4), end: date(2027, 2, 1)), calendar: calendar)
        }
        let plain = find([event("BIO 201", 4)])[0]
        XCTAssertEqual([plain.savedAs, plain.otherTitles], [nil, nil])
        let titled = find([event("BIO 201 - Introduction to Biology", 4)])[0]
        XCTAssertEqual(titled.titles, ["BIO 201 - Introduction to Biology"])
        XCTAssertEqual(titled.savedAs, "Saved as “BIO 201”")
        let topics = find([event("BIO 201: A", 4), event("BIO 201: B", 11), event("BIO 201: C", 18), event("BIO 201: D", 25), event("BIO 201: E", 6)])[0]
        XCTAssertEqual(topics.otherTitles, "Also “BIO 201: B”, “BIO 201: C”, “BIO 201: D” and 1 more")
        XCTAssertNil(find([event("Counseling - SSB 210", 4)])[0].savedAs)
    }

    func testAPictureWithoutTextOrThatIsNoPicture() async {
        do {
            _ = try await ScreenshotReader.classes(in: Data("hello".utf8))
            XCTFail("that isn't a picture")
        } catch {}
    }
}
