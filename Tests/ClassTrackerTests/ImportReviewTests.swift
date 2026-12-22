import XCTest
import ClassDomain
@testable import ClassTracker

/// The check screen's rules: an import never touches what's there without being told to, and whatever
/// could cost a point is asked before anything is saved.
final class ImportReviewTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func day(_ m: Int, _ d: Int) -> CalendarDay { CalendarDay(year: 2027, month: m, day: d) }
    private func jan(_ d: Int) -> CalendarDay { day(1, d) }
    private var now: Date { date(2027, 1, 4, 8) }   // a Monday, before class

    /// The days a saved entry has class on.
    private func classDays(_ entry: TimetableEntry, days: Int = 30) -> [CalendarDay] {
        let schedule = TimetableConversion.schedule(entries: [entry], places: [], preserving: Schedule(), calendar: calendar, now: now)
        return schedule.occurrences(from: now, days: days, calendar: calendar).map { CalendarDay($0.start, calendar: calendar) }
    }

    private func found(_ classes: [ImportedClass], looked: ClosedRange<CalendarDay>? = nil) -> TimetableImportResult {
        TimetableImportResult(classes: TimetableImport.ordered(classes), lookedAt: looked)
    }

    private func bio(_ days: Set<Int> = [2, 4], _ start: Int = 540, end: Int? = 590, recurrence: MeetingRecurrence? = .weekly) -> ImportedClass {
        ImportedClass(name: "BIO 201", weekdays: days, startMinute: start, endMinute: end, recurrence: recurrence)
    }

    private func existing(_ days: [Int] = [2, 4], start: Int = 540, until: Date? = nil) -> TimetableEntry {
        TimetableEntry(id: "bio", name: "Bio 201", placeID: "sci", weekdays: days, startMinute: start, endMinute: start + 50,
                       termStart: date(2026, 9, 1), termEnd: until ?? date(2027, 4, 9))
    }

    private func review(_ classes: [ImportedClass], _ saved: [TimetableEntry] = [], looked: ClosedRange<CalendarDay>? = nil,
                        marked: [String: Set<CalendarDay>] = [:], now: Date? = nil) -> ImportReview {
        ImportReview(result: found(classes, looked: looked), existing: saved, marked: marked, now: now ?? self.now, calendar: calendar)
    }

    /// Events as they come from a calendar, all the way to the check screen.
    private func fromCalendar(_ events: [(title: String, day: Int, hour: Int, original: (day: Int, hour: Int)?)], _ saved: [TimetableEntry] = [],
                              until: Date? = nil, count: Int? = nil, weeks: Int = 4) -> ImportReview {
        let range = DateInterval(start: date(2027, 1, 4), end: calendar.date(byAdding: .day, value: 7 * weeks, to: date(2027, 1, 4))!)
        let plain = events.map { e in
            let start = date(2027, 1, e.day, e.hour)
            return CalendarEvent(title: e.title, start: start, end: start.addingTimeInterval(3000), isDetached: e.original != nil,
                                 originalStart: e.original.map { date(2027, 1, $0.day, $0.hour) }, rule: .weekly(1),
                                 seriesStart: date(2027, 1, 4, 9), seriesEnd: until, count: count)
        }
        let candidates = CalendarRepetition.candidates(plain, in: range, calendar: calendar)
        return review(candidates.flatMap(\.classes), saved, looked: jan(4)...CalendarDay(range.end.addingTimeInterval(-1), calendar: calendar))
    }

    // MARK: The term

    func testNewClassesAreSavedWithTheChosenTerm() throws {
        var review = review([bio()])
        XCTAssertNil(review.termEnd)
        XCTAssertEqual(review.firstProblem, "Set the last day of your term.", "a picture doesn't say when the term ends")
        XCTAssertNil(review.plan())
        review.setTerm(end: date(2027, 5, 1))
        let plan = try XCTUnwrap(review.plan(makeID: { "new" }))
        XCTAssertEqual(plan.updates, [])
        XCTAssertEqual(plan.inserts.map(\.entry.id), ["new"])
        XCTAssertEqual(plan.inserts[0].entry.termEnd, date(2027, 5, 1))
        XCTAssertFalse(plan.inserts[0].entry.hasPlace)
    }

    func testTheTermFollowsTheClassesThatAreThere() {
        XCTAssertEqual(review([bio()], [existing()]).termEnd, date(2027, 4, 9))
        XCTAssertNil(review([bio()], [existing(until: date(2027, 1, 15))]).termEnd, "that term is nearly over")
    }

    func testChangingTheTermMovesTheNextOne() {
        var lab = bio([5], 870, end: 990)
        lab.recurrence = nil
        var review = review([lab])
        review.setTerm(start: date(2027, 1, 11))
        XCTAssertEqual(review.items[0].draft.twoWeekChoices(now: now, calendar: calendar), [jan(14), jan(21)])
    }

    // MARK: 1. First and last days

    func testAClassStartsOnItsOwnFirstDay() throws {
        var review = fromCalendar([("BIO 201", 11, 9, nil), ("BIO 201", 18, 9, nil), ("BIO 201", 25, 9, nil)])
        review.setTerm(end: date(2027, 4, 9))
        let entry = try XCTUnwrap(review.plan()).inserts[0].entry
        XCTAssertEqual(classDays(entry), [jan(11), jan(18), jan(25), day(2, 1)], "not 4 January: that would be Missed")
    }

    func testASeriesThatEndsAfterThreeTimes() throws {
        let entry = try XCTUnwrap(fromCalendar([("BIO 201", 4, 9, nil), ("BIO 201", 11, 9, nil)], count: 3).plan()).inserts[0].entry
        XCTAssertEqual(classDays(entry), [jan(4), jan(11), jan(18)])
    }

    func testASplitSeries() throws {
        // 9:00 until 11 January, 10:00 from the 18th.
        var early = bio([2]), late = bio([2], 600, end: 650)
        (early.firstDay, early.lastDay) = (jan(4), jan(11))
        late.firstDay = jan(18)
        var review = review([early, late])
        review.setTerm(end: date(2027, 2, 1))
        let entries = try XCTUnwrap(review.plan()).inserts.map(\.entry)
        XCTAssertEqual(entries.map { classDays($0) }, [[jan(4), jan(11)], [jan(18), jan(25), day(2, 1)]])
        XCTAssertEqual(entries.map(\.startMinute), [540, 600])
    }

    func testAnUnknownLastDayIsAsked() throws {
        var c = bio()
        c.asksLastDay = true
        c.firstDay = jan(4)
        var review = review([c])
        XCTAssertEqual(review.firstProblem, "BIO 201: set its last day.")
        review.setLastDay(review.items[0].id, date(2027, 1, 13))
        XCTAssertEqual(classDays(try XCTUnwrap(review.plan()).inserts[0].entry), [jan(4), jan(6), jan(11), jan(13)])
    }

    func testTheCalendarsOwnEndIsUsed() throws {
        var c = bio()
        c.lastDay = day(3, 26)
        XCTAssertEqual(try XCTUnwrap(review([c]).plan()).inserts[0].entry.termEnd, date(2027, 3, 26))
    }

    func testDatesChangedByHandAreItsOwn() throws {
        var review = review([bio(), bio([5], 870, end: 990)])
        var draft = review.items[0].draft
        draft.termStart = date(2027, 1, 11)
        review.update(review.items[0].id, to: draft, lastDay: date(2027, 1, 20))
        review.setTerm(end: date(2027, 1, 22))
        let entries = try XCTUnwrap(review.plan()).inserts.map(\.entry)
        XCTAssertEqual(classDays(entries[0]), [jan(11), jan(13), jan(18), jan(20)])
        XCTAssertEqual(classDays(entries[1]), [jan(7), jan(14), jan(21)])
    }

    // MARK: 13. Series that are over

    func testASeriesThatIsOverIsLeftOut() {
        var c = bio()
        c.firstDay = CalendarDay(year: 2026, month: 9, day: 7)
        c.lastDay = CalendarDay(year: 2026, month: 12, day: 18)
        let review = review([c, bio([5], 870, end: 990)])
        XCTAssertEqual(review.items.count, 1)
        XCTAssertEqual(review.leftOut.map(\.canAdd), [false])
        XCTAssertTrue(review.leftOut[0].reason.hasPrefix("It’s over"))
        // Until tomorrow, but its last class was today a week ago.
        var almost = bio([6])
        almost.lastDay = jan(5)
        XCTAssertTrue(self.review([almost]).items.isEmpty)
    }

    func testWhatWasLeftOutCanBeAdded() {
        var exam = bio([6], 600, end: 700)
        exam.name = "BIO 201 midterm"
        exam.notes = [.notAClass]
        var review = ImportReview(result: TimetableImportResult(classes: [bio()], leftOut: [exam]), existing: [], now: now, calendar: calendar)
        XCTAssertEqual(review.items.count, 1)
        XCTAssertFalse(review.leftOut[0].reason.isEmpty)
        review.addLeftOut(review.leftOut[0].id)
        XCTAssertEqual(review.items.map(\.draft.name), ["BIO 201", "BIO 201 midterm"])
        XCTAssertEqual(review.items[1].notes, [])
        XCTAssertTrue(review.leftOut.isEmpty)
    }

    // MARK: 2. Importing again

    func testADuplicateIsNotAddedAgain() throws {
        let review = review([bio()], [existing()])
        XCTAssertTrue(review.items[0].isSkipped)
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())
    }

    func testImportingAgainFollowsAMovedClass() throws {
        // Saved for Mondays at 9:00; the calendar moved 11 January to Tuesday at 13:00.
        let saved = existing([2])
        var review = fromCalendar([("BIO 201", 4, 9, nil), ("BIO 201", 12, 13, (11, 9)), ("BIO 201", 18, 9, nil), ("BIO 201", 25, 9, nil)], [saved])
        XCTAssertEqual(review.items.count, 1, "Tuesday isn't a class of its own")
        XCTAssertEqual(review.items[0].match, .duplicate(existingID: "bio"))
        let move = try XCTUnwrap(review.moves(review.items[0]).first)
        XCTAssertEqual([move.needsMark, move.needsClass], [true, true])
        XCTAssertEqual(review.offDays(review.items[0]).missing, [])
        XCTAssertNil(review.plan(), "an answer first")

        review.change(review.items[0].id) { $0.follows[move.move] = false }
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan(), "neither of the two")
        review.change(review.items[0].id) { $0.follows[move.move] = true }
        let plan = try XCTUnwrap(review.plan(makeID: { "moved" }))
        XCTAssertEqual(plan.marks, [ImportReview.Plan.Mark(day: jan(11), classIDs: ["bio"], name: "Bio 201")])
        XCTAssertEqual(plan.updates, [])
        XCTAssertEqual(plan.inserts.map(\.entry.startMinute), [780])
        XCTAssertEqual(plan.inserts.flatMap { classDays($0.entry) }, [jan(12)])
        XCTAssertEqual(plan.inserts[0].entry.name, "Bio 201")

        // And once more: nothing left to ask.
        let again = fromCalendar([("BIO 201", 4, 9, nil), ("BIO 201", 12, 13, (11, 9)), ("BIO 201", 18, 9, nil), ("BIO 201", 25, 9, nil)],
                                 [saved, plan.inserts[0].entry])
        XCTAssertEqual(again.moves(again.items[0]).map(\.needsClass), [false], "only the mark, if that is gone")
    }

    func testAMovedClassWithoutItsSeriesIsLinkedToTheSavedOne() throws {
        // Only the moved one is in the chosen dates.
        let review = fromCalendar([("BIO 201", 12, 13, (11, 9))], [existing([2])], weeks: 2)
        XCTAssertEqual(review.items.map(\.match), [.duplicate(existingID: "bio")])
        XCTAssertEqual(review.moves(review.items[0]).map(\.move.from), [jan(11)])
    }

    func testImportingAgainOffersDaysOffForSavedClasses() throws {
        var c = bio([2])
        c.firstDay = jan(4)
        c.seenDays = [jan(4), jan(25)]
        c.cancelledDays = [jan(11)]
        c.daysOff = [jan(18)]
        var review = review([c], [existing([2])], looked: jan(4)...jan(31))
        XCTAssertTrue(review.items[0].isSkipped)
        XCTAssertEqual(review.offDays(review.items[0]).cancelled, [jan(11)])
        XCTAssertEqual(review.offDays(review.items[0]).missing, [jan(18)])
        // 10: cancelled is on at first, not there is off.
        XCTAssertEqual(try XCTUnwrap(review.plan()).marks.map(\.day), [jan(11)])
        review.change(review.items[0].id) { $0.marksMissing = true }
        XCTAssertEqual(try XCTUnwrap(review.plan()).marks.map(\.day), [jan(11), jan(18)])
        XCTAssertEqual(try XCTUnwrap(review.plan()).marks.map(\.classIDs), [["bio"], ["bio"]])
        review.change(review.items[0].id) { $0.marksCancelled = false }
        XCTAssertEqual(try XCTUnwrap(review.plan()).marks.map(\.day), [jan(18)])
        // Not offered twice.
        let marked = self.review([c], [existing([2])], looked: jan(4)...jan(31), marked: ["bio": [jan(11), jan(18)]])
        XCTAssertEqual(marked.offDays(marked.items[0]).cancelled + marked.offDays(marked.items[0]).missing, [])
    }

    func testDaysBeforeTheFirstOneSeenAreOfferedForASavedClass() {
        // Deleted from the calendar on 4 January: for a new class that's just before it starts.
        var c = bio([2])
        c.firstDay = jan(11)
        c.seenDays = [jan(11), jan(18), jan(25)]
        let saved = review([c], [existing([2])], looked: jan(4)...jan(31))
        XCTAssertEqual(saved.offDays(saved.items[0]).missing, [jan(4)])
        let new = review([c], looked: jan(4)...jan(31))
        XCTAssertEqual(new.offDays(new.items[0]).missing, [])
    }

    func testDaysOffFollowTheSwitchForANewClass() throws {
        var c = bio()
        (c.firstDay, c.lastDay) = (jan(4), day(3, 26))
        c.cancelledDays = [jan(4)]
        c.daysOff = [jan(18)]
        var review = review([c])
        XCTAssertEqual(try XCTUnwrap(review.plan(makeID: { "new" })).marks, [ImportReview.Plan.Mark(day: jan(4), classIDs: ["new"], name: "BIO 201")])
        review.change(review.items[0].id) { $0.marksMissing = true }
        XCTAssertEqual(try XCTUnwrap(review.plan()).marks.map(\.day), [jan(4), jan(18)])
        // After class it's too late for today.
        let later = self.review([c], now: date(2027, 1, 4, 12))
        XCTAssertEqual(later.offDays(later.items[0]).cancelled, [])
    }

    // MARK: 3. Terms

    func testTheSameClassInANewTermIsAdded() throws {
        var review = review([bio()], [existing(until: date(2026, 12, 18))])
        XCTAssertEqual(review.items.map(\.match), [.new])
        review.setTerm(end: date(2027, 4, 30))
        let plan = try XCTUnwrap(review.plan())
        XCTAssertEqual(plan.inserts.count, 1)
        XCTAssertEqual(plan.updates, [], "last term is history")
    }

    func testAShorterTermIsAskedAbout() throws {
        let chem = TimetableEntry(id: "chem", name: "CHEM 110", weekdays: [3], startMinute: 660, endMinute: 735, termStart: date(2026, 9, 1), termEnd: date(2027, 4, 9))
        var review = review([bio()], [existing(until: date(2027, 1, 29)), chem])
        XCTAssertEqual(review.items.map(\.match), [.otherDates(existingID: "bio")])
        XCTAssertNil(review.plan())
        review.change(review.items[0].id) { $0.decision = .skip }
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())
        review.change(review.items[0].id) { $0.decision = .replace }
        let entry = try XCTUnwrap(review.plan()).updates[0].entry
        XCTAssertEqual(entry.termEnd, date(2027, 4, 9))
        XCTAssertEqual(entry.termStart, date(2026, 9, 1))
        XCTAssertEqual([entry.name, entry.placeID], ["Bio 201", "sci"])
    }

    func testASeriesThatStopsEarlierIsAskedAbout() throws {
        var c = bio()
        (c.firstDay, c.lastDay) = (jan(4), jan(13))
        c.seenDays = [jan(4), jan(6), jan(11), jan(13)]
        var review = review([c], [existing()], looked: jan(4)...jan(31))
        XCTAssertEqual(review.items.map(\.match), [.otherDates(existingID: "bio")])
        XCTAssertEqual(review.offDays(review.items[0]).missing, [], "after its end it's not a day off")
        review.change(review.items[0].id) { $0.decision = .replace }
        XCTAssertEqual(try XCTUnwrap(review.plan()).updates[0].entry.termEnd, date(2027, 1, 13))
    }

    // MARK: Changed classes

    func testAChangedClassNeedsAnAnswer() throws {
        var review = review([bio([2, 4], 600, end: 650)], [existing()])
        XCTAssertNil(review.plan(), "never replaced without asking")
        let id = review.items[0].id

        review.change(id) { $0.decision = .skip }
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())

        review.change(id) { $0.decision = .keepBoth }
        XCTAssertEqual(try XCTUnwrap(review.plan(makeID: { "new" })).inserts.map(\.entry.id), ["new"])

        review.change(id) { $0.decision = .replace }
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

    func testAChangeThatStartsLaterLeavesTheWeeksBefore() throws {
        // From 18 January at 10:00; until then it's still at 9:00.
        var c = bio([2], 600, end: 650)
        c.firstDay = jan(18)
        var review = review([c], [existing([2])])
        review.change(review.items[0].id) { $0.decision = .replace }
        let plan = try XCTUnwrap(review.plan(makeID: { "new" }))
        XCTAssertEqual(plan.updates.map(\.entry.id), ["bio"])
        XCTAssertEqual(plan.updates.map(\.entry.startMinute), [540])
        XCTAssertEqual(classDays(plan.updates[0].entry), [jan(4), jan(11)])
        XCTAssertEqual(classDays(plan.inserts[0].entry), [jan(18), jan(25), day(2, 1)])
        XCTAssertEqual(plan.inserts[0].entry.placeID, "sci")
    }

    func testASecondMeetingOfAKnownClassIsNew() {
        let review = review([bio(), bio([5], 870, end: 990)], [existing()])
        XCTAssertEqual(review.items.map(\.match), [.duplicate(existingID: "bio"), .new])
        XCTAssertEqual(review.plan()?.inserts.count, 1)
    }

    // MARK: 4. Two classes at once

    func testAnotherNameAtTheSameTimeNeedsAnAnswer() throws {
        var c = bio()
        c.name = "Introduction to Biology"
        var review = review([c], [existing()])
        let id = review.items[0].id
        XCTAssertEqual(review.items[0].clash, "bio")
        XCTAssertNil(review.plan())
        review.change(id) { $0.keepsClash = true }
        XCTAssertEqual(try XCTUnwrap(review.plan()).inserts.count, 1)
        review.change(id) { $0.sameAs = "bio" }
        XCTAssertEqual(review.items[0].match, .duplicate(existingID: "bio"))
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())
    }

    func testTheSameClassUnderAnotherNameAtAnotherTimeKeepsItsName() throws {
        var c = bio([2, 4], 550, end: 600)
        c.name = "Introduction to Biology"
        var review = review([c], [existing()])
        review.change(review.items[0].id) { $0.sameAs = "bio" }
        XCTAssertEqual(review.items[0].match, .differs(existingID: "bio"))
        XCTAssertNil(review.plan())
        review.change(review.items[0].id) { $0.decision = .replace }
        let entry = try XCTUnwrap(review.plan()).updates[0].entry
        XCTAssertEqual(entry.name, "Bio 201")
        XCTAssertEqual(entry.startMinute, 550)
    }

    func testTwoFoundClassesAtOnceNeedAnAnswer() throws {
        var c = bio()
        c.name = "Introduction to Biology"
        var review = review([bio(), c])
        review.setTerm(end: date(2027, 4, 9))
        XCTAssertEqual(review.items.map { $0.sameTimeAs != nil }, [false, true])
        XCTAssertNil(review.plan())
        review.change(review.items[1].id) { $0.keepsSameTime = true }
        XCTAssertEqual(try XCTUnwrap(review.plan()).inserts.count, 2)
        review.remove(review.items[1].id)
        XCTAssertEqual(try XCTUnwrap(review.plan()).inserts.count, 1)
    }

    // MARK: 15. Which one is the class

    func testTwoCodesNeedAnAnswer() throws {
        var c = bio()
        c.name = ""
        c.nameChoices = ["KRB 101", "ZOL 201"]
        var review = review([c])
        review.setTerm(end: date(2027, 4, 9))
        XCTAssertEqual(review.firstProblem, "Choose which one is the class.")
        var both = review
        review.chooseName(review.items[0].id, "ZOL 201")
        XCTAssertEqual(try XCTUnwrap(review.plan()).inserts.map { [$0.entry.name, $0.room] }, [["ZOL 201", "KRB 101"]])
        both.chooseAllNames(both.items[0].id)
        XCTAssertEqual(try XCTUnwrap(both.plan()).inserts.map(\.entry.name), ["KRB 101", "ZOL 201"])
    }

    // MARK: Missing things

    func testMissingThingsBlockSaving() throws {
        var review = review([bio(end: nil), ImportedClass(name: "BIO lab", weekdays: [5], startMinute: 870, endMinute: nil, recurrence: nil)])
        review.setTerm(end: date(2027, 4, 9))
        XCTAssertNil(review.plan())
        XCTAssertEqual(review.withoutEnd.count, 2)
        review.setLength(50)
        XCTAssertEqual(review.items.map(\.draft.endMinute), [590, 920])
        XCTAssertEqual(review.firstProblem, "BIO lab: choose how often it is.")
        review.change(review.items[1].id) { $0.draft.howOften = .everyTwoWeeks }
        let plan = try XCTUnwrap(review.plan())
        XCTAssertEqual(classDays(plan.inserts[1].entry, days: 20), [jan(7), jan(21)])
    }

    func testEditingClearsTheNotes() {
        var c = bio()
        c.notes = [.hardToRead]
        var review = review([c])
        XCTAssertEqual(review.items[0].notes, [.hardToRead])
        review.update(review.items[0].id, to: review.items[0].draft)
        XCTAssertEqual(review.items[0].notes, [])
        review.remove(review.items[0].id)
        XCTAssertTrue(review.items.isEmpty)
    }

    func testAClassTypedInUsesTheTerm() throws {
        var review = review([bio()])
        var draft = ClassDraft(now: now, calendar: calendar)
        draft.name = "ART 110"
        draft.weekdays = [6]
        review.add(draft)
        XCTAssertEqual(review.firstProblem, "Set the last day of your term.")
        review.setTerm(end: date(2027, 1, 16))
        XCTAssertEqual(try XCTUnwrap(review.plan()).inserts.map { classDays($0.entry) }, [[jan(4), jan(6), jan(11), jan(13)], [jan(8), jan(15)]])
    }
}
