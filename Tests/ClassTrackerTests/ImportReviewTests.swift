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

    /// The saved class after "Looks right", as `ImportSaver` does it.
    private func saved(_ plan: ImportReview.Plan, _ old: TimetableEntry, now: Date? = nil) -> TimetableEntry {
        plan.updates.filter { $0.entry.id == old.id }.reduce(old) { entry, change in
            TimetableConversion.applyEdit(old: entry, edited: change.entry, now: now ?? self.now, calendar: calendar, startingOn: change.startsOn?.date(in: calendar))
        }
    }

    private func existing(_ days: [Int] = [2, 4], start: Int = 540, until: Date? = nil) -> TimetableEntry {
        TimetableEntry(id: "bio", name: "Bio 201", placeID: "sci", weekdays: days, startMinute: start, endMinute: start + 50,
                       termStart: date(2026, 9, 1), termEnd: until ?? date(2027, 4, 9))
    }

    private func review(_ classes: [ImportedClass], _ saved: [TimetableEntry] = [], looked: ClosedRange<CalendarDay>? = nil,
                        marked: [String: Set<CalendarDay>] = [:], followed: [FollowedMove] = [], now: Date? = nil) -> ImportReview {
        ImportReview(result: found(classes, looked: looked), existing: saved, marked: marked, followed: followed, now: now ?? self.now, calendar: calendar)
    }

    /// Events as they come from a calendar, all the way to the check screen.
    private func fromCalendar(_ events: [(title: String, day: Int, hour: Int, original: (day: Int, hour: Int)?)], _ saved: [TimetableEntry] = [],
                              until: Date? = nil, count: Int? = nil, weeks: Int = 4, cancelled: Set<Int> = [],
                              marked: [String: Set<CalendarDay>] = [:], followed: [FollowedMove] = [], now: Date? = nil) -> ImportReview {
        let range = DateInterval(start: date(2027, 1, 4), end: calendar.date(byAdding: .day, value: 7 * weeks, to: date(2027, 1, 4))!)
        let plain = events.map { e in
            let start = date(2027, 1, e.day, e.hour)
            return CalendarEvent(title: e.title, start: start, end: start.addingTimeInterval(3000), isCancelled: cancelled.contains(e.day), isDetached: e.original != nil,
                                 originalStart: e.original.map { date(2027, 1, $0.day, $0.hour) }, rule: .weekly(1),
                                 seriesStart: date(2027, 1, 4, 9), seriesEnd: until, count: count)
        }
        let candidates = CalendarRepetition.candidates(plain, in: range, calendar: calendar)
        return review(candidates.flatMap(\.classes), saved, looked: jan(4)...CalendarDay(range.end.addingTimeInterval(-1), calendar: calendar),
                      marked: marked, followed: followed, now: now)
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
        var lab = bio([5], 870, end: 990)
        lab.name = "BIO 201 lab"
        var review = review([bio(), lab])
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

    // MARK: A followed move that changes again

    private typealias Event = (title: String, day: Int, hour: Int, original: (day: Int, hour: Int)?)
    /// Every Monday but the 11th, and what became of that one.
    private func mondays(_ more: Event...) -> [Event] { [("BIO 201", 4, 9, nil), ("BIO 201", 18, 9, nil), ("BIO 201", 25, 9, nil)] + more }

    /// Saved for Mondays; 11 January was moved to the 12th at 13:00 and followed.
    private func afterFollowing() throws -> (saved: [TimetableEntry], followed: [FollowedMove], marked: [String: Set<CalendarDay>]) {
        let saved = existing([2])
        var review = fromCalendar(mondays(("BIO 201", 12, 13, (11, 9))), [saved])
        let move = try XCTUnwrap(review.moves(review.items[0]).first)
        review.change(review.items[0].id) { $0.follows[move.move] = true }
        let plan = try XCTUnwrap(review.plan(makeID: { "extra" }))
        XCTAssertEqual(plan.links, [FollowedMove(classID: "bio", from: jan(11), usualStart: 540, to: jan(12), startMinute: 780, endMinute: 830, addedID: "extra")])
        XCTAssertEqual(plan.unlinks, [])
        return ([saved, plan.inserts[0].entry], plan.links, ["bio": [jan(11)]])
    }

    func testAFollowedMoveThatDidNotChangeAsksNothing() throws {
        let (saved, followed, marked) = try afterFollowing()
        let review = fromCalendar(mondays(("BIO 201", 12, 13, (11, 9))), saved, marked: marked, followed: followed)
        XCTAssertEqual(review.moves(review.items[0]), [])
        XCTAssertEqual(review.takenBack(review.items[0]), [])
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())
    }

    func testAClassMovedAgainReplacesTheDayThatWasAdded() throws {
        let (saved, followed, marked) = try afterFollowing()
        for (day, hour) in [(13, 13), (12, 15)] {
            var review = fromCalendar(mondays(("BIO 201", day, hour, (11, 9))), saved, marked: marked, followed: followed)
            XCTAssertEqual(review.items.map(\.match), [.duplicate(existingID: "bio")], "the added day isn't another BIO 201")
            let move = try XCTUnwrap(review.moves(review.items[0]).first)
            XCTAssertEqual(move.replaces, followed[0])
            XCTAssertNil(review.plan(), "an answer first")
            review.change(review.items[0].id) { $0.follows[move.move] = false }
            XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan(), "it stays on the 12th")
            review.change(review.items[0].id) { $0.follows[move.move] = true }
            let plan = try XCTUnwrap(review.plan(makeID: { "again" }))
            XCTAssertEqual(plan.removals, ["extra"])
            XCTAssertEqual(plan.inserts.map(\.entry.startMinute), [hour * 60])
            XCTAssertEqual(plan.inserts.flatMap { classDays($0.entry) }, [jan(day)])
            XCTAssertEqual(plan.marks, [], "the 11th is off already")
            XCTAssertEqual(plan.unlinks, followed)
            XCTAssertEqual(plan.links.map(\.to), [jan(day)])
            XCTAssertEqual(plan.links.map(\.from), [jan(11)])
        }
    }

    func testAMoveThatIsPutBack() throws {
        let (saved, followed, marked) = try afterFollowing()
        var review = fromCalendar(mondays(("BIO 201", 11, 9, nil)), saved, marked: marked, followed: followed)
        let back = try XCTUnwrap(review.takenBack(review.items[0]).first)
        XCTAssertEqual(back.reason, .putBack)
        XCTAssertNil(review.plan(), "nothing goes without asking")
        review.change(review.items[0].id) { $0.takesBack[back.link] = false }
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())
        review.change(review.items[0].id) { $0.takesBack[back.link] = true }
        let plan = try XCTUnwrap(review.plan())
        XCTAssertEqual(plan.removals, ["extra"])
        XCTAssertEqual(plan.marks.map(\.day), [jan(11)])
        XCTAssertEqual(plan.marks.map(\.putsBack), [true])
        XCTAssertEqual(plan.unlinks, followed)
        XCTAssertEqual(plan.inserts, [])
    }

    func testAMoveThatIsCancelledOrGone() throws {
        let (saved, followed, marked) = try afterFollowing()
        let cancelled = fromCalendar(mondays(("BIO 201", 11, 9, nil)), saved, cancelled: [11], marked: marked, followed: followed)
        let gone = fromCalendar(mondays(), saved, marked: marked, followed: followed)
        for (found, reason) in [(cancelled, ImportReview.TakenBack.Reason.cancelled), (gone, .gone)] {
            var review = found
            let back = try XCTUnwrap(review.takenBack(review.items[0]).first)
            XCTAssertEqual(back.reason, reason)
            XCTAssertNil(review.plan())
            review.change(review.items[0].id) { $0.takesBack[back.link] = true }
            let plan = try XCTUnwrap(review.plan())
            XCTAssertEqual(plan.removals, ["extra"])
            XCTAssertEqual(plan.marks, [], "the 11th stays off")
        }
    }

    func testADayThatHasBeenIsNeverTakenBack() throws {
        let (saved, followed, marked) = try afterFollowing()
        // The added class is on the 12th from 13:00 to 13:50.
        for (now, asks) in [(date(2027, 1, 12, 9), true), (date(2027, 1, 12, 13, 5), false), (date(2027, 1, 13, 9), false)] {
            let gone = fromCalendar(mondays(), saved, marked: marked, followed: followed, now: now)
            XCTAssertEqual(gone.takenBack(gone.items[0]).count, asks ? 1 : 0, "\(now)")
        }
        let late = date(2027, 1, 13, 9)
        var again = fromCalendar(mondays(("BIO 201", 14, 13, (11, 9))), saved, marked: marked, followed: followed, now: late)
        let move = try XCTUnwrap(again.moves(again.items[0]).first)
        XCTAssertNil(move.replaces)
        XCTAssertEqual(move.alsoOn, jan(12), "said on the card")
        again.change(again.items[0].id) { $0.follows[move.move] = true }
        let plan = try XCTUnwrap(again.plan())
        XCTAssertEqual(plan.removals, [])
        XCTAssertEqual(plan.updates, [])
        // Put back after the 11th has been: that day stays off.
        let back = fromCalendar(mondays(("BIO 201", 11, 9, nil)), saved, marked: marked, followed: followed, now: date(2027, 1, 12, 9))
        XCTAssertEqual(back.takenBack(back.items[0]).map(\.unmarks), [false])
    }

    func testOnlyTheDayOfTheMoveGoes() throws {
        // Two moves at one time are one class with two days.
        let saved = existing([2])
        let moved: [Event] = [("BIO 201", 4, 9, nil), ("BIO 201", 12, 13, (11, 9)), ("BIO 201", 19, 13, (18, 9)), ("BIO 201", 25, 9, nil)]
        var review = fromCalendar(moved, [saved])
        for m in review.moves(review.items[0]) { review.change(review.items[0].id) { $0.follows[m.move] = true } }
        let plan = try XCTUnwrap(review.plan(makeID: { "extra" }))
        XCTAssertEqual(plan.links.count, 2)
        let all = [saved, plan.inserts[0].entry]
        var next = fromCalendar([("BIO 201", 4, 9, nil), ("BIO 201", 11, 9, nil), ("BIO 201", 19, 13, (18, 9)), ("BIO 201", 25, 9, nil)], all,
                                marked: ["bio": [jan(11), jan(18)]], followed: plan.links)
        let back = next.takenBack(next.items[0])
        XCTAssertEqual(back.map(\.link.to), [jan(12)])
        next.change(next.items[0].id) { $0.takesBack[back[0].link] = true }
        let last = try XCTUnwrap(next.plan())
        XCTAssertEqual(last.removals, [])
        XCTAssertEqual(last.updates.map(\.entry.id), ["extra"])
        XCTAssertEqual(last.updates.flatMap { classDays($0.entry) }, [jan(19)])
    }

    func testNothingIsTakenBackWithoutLooking() throws {
        let (saved, followed, marked) = try afterFollowing()
        // Another class, a picture, other dates, or a day the user changed: the import says nothing.
        let chem = ImportedClass(name: "CHEM 110", weekdays: [3], startMinute: 660, endMinute: 735)
        let other = review([chem], saved, looked: jan(4)...jan(31), marked: marked, followed: followed)
        XCTAssertEqual(other.items.flatMap(other.takenBack), [])
        let picture = review([bio([2])], saved, marked: marked, followed: followed)
        XCTAssertEqual(picture.items.flatMap(picture.takenBack), [])
        let later = review([bio([2])], saved, looked: jan(18)...jan(31), marked: marked, followed: followed)
        XCTAssertEqual(later.items.flatMap(later.takenBack), [])
        var changed = saved
        changed[1].recurrence = .exactDates([jan(14)])
        let theirs = fromCalendar(mondays(), changed, marked: marked, followed: followed)
        XCTAssertEqual(theirs.items.flatMap(theirs.takenBack), [])
    }

    func testFollowedMovesAreRemembered() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ImportReviewTests"))
        defaults.removePersistentDomain(forName: "ImportReviewTests")
        func link(_ from: Int, _ to: Int) -> FollowedMove {
            FollowedMove(classID: "bio", from: jan(from), usualStart: 540, to: jan(to), startMinute: 780, endMinute: 830, addedID: "extra")
        }
        XCTAssertEqual(FollowedMoveStore.all(defaults), [])
        FollowedMoveStore.update(adding: [link(11, 12), link(18, 19)], removing: [], now: now, calendar: calendar, defaults: defaults)
        XCTAssertEqual(FollowedMoveStore.all(defaults), [link(11, 12), link(18, 19)])
        FollowedMoveStore.update(adding: [link(11, 13)], removing: [link(11, 12)], now: now, calendar: calendar, defaults: defaults)
        XCTAssertEqual(FollowedMoveStore.all(defaults), [link(18, 19), link(11, 13)])
        FollowedMoveStore.update(adding: [], removing: [], now: date(2027, 2, 16), calendar: calendar, defaults: defaults)
        XCTAssertEqual(FollowedMoveStore.all(defaults), [link(18, 19)], "a month ago is history")
        defaults.removePersistentDomain(forName: "ImportReviewTests")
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

    func testAPictureDoesNotMoveTheFirstDay() throws {
        // Ours starts on 18 January; the picture has no dates.
        var saved = existing([2])
        saved.termStart = date(2027, 1, 18)
        var times = review([bio([2], 600, end: 650)], [saved])
        times.setTerm(end: date(2027, 4, 9))
        times.change(times.items[0].id) { $0.decision = .replace }
        let changed = try XCTUnwrap(times.plan()).updates[0].entry
        XCTAssertEqual(changed.termStart, date(2027, 1, 18))
        XCTAssertEqual(changed.startMinute, 600)
        XCTAssertFalse(times.needsTermStart, "nothing uses it")

        saved.termEnd = date(2027, 1, 29)
        var dates = review([bio([2])], [saved])
        dates.setTerm(end: date(2027, 4, 9))
        XCTAssertEqual(dates.items.map(\.match), [.otherDates(existingID: "bio")])
        XCTAssertFalse(dates.foundDates(dates.items[0]).contains("Found"), "nobody found a date")
        XCTAssertFalse(dates.foundDates(dates.items[0]).contains(ClassText.date(now)))
        dates.change(dates.items[0].id) { $0.decision = .replace }
        let longer = try XCTUnwrap(dates.plan()).updates[0].entry
        XCTAssertEqual([longer.termStart, longer.termEnd], [date(2027, 1, 18), date(2027, 4, 9)])
    }

    func testFoundDatesSayWhatWasFound() {
        func text(_ first: CalendarDay?, _ last: CalendarDay?) -> String {
            var c = bio([2])
            (c.firstDay, c.lastDay) = (first, last)
            var r = review([c])
            r.setTerm(end: date(2027, 4, 9))
            return r.foundDates(r.items[0])
        }
        XCTAssertEqual(text(jan(11), day(3, 26)), "Found: \(ClassText.term(date(2027, 1, 11), date(2027, 3, 26)))")
        XCTAssertEqual(text(jan(11), nil), "Found: from \(ClassText.date(date(2027, 1, 11)))\nYour term: until \(ClassText.date(date(2027, 4, 9)))")
        XCTAssertEqual(text(nil, day(3, 26)), "Found: until \(ClassText.date(date(2027, 3, 26)))")
        XCTAssertEqual(text(nil, nil), "Your term: until \(ClassText.date(date(2027, 4, 9)))")
    }

    func testASeriesThatStopsEarlierIsAskedAbout() throws {
        var c = bio()
        (c.firstDay, c.lastDay) = (jan(4), jan(13))
        c.seenDays = [jan(4), jan(6), jan(11), jan(13)]
        var review = review([c], [existing()], looked: jan(4)...jan(31))
        XCTAssertEqual(review.items.map(\.match), [.differs(existingID: "bio")])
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
        XCTAssertEqual(review.timelines(review.items[0])?.after.map(\.from), [date(2027, 1, 4), date(2027, 1, 18)])
        let plan = try XCTUnwrap(review.plan())
        XCTAssertEqual(plan.inserts, [], "it stays one class")
        XCTAssertEqual(plan.updates.map(\.entry.id), ["bio"])
        XCTAssertEqual(plan.updates.map(\.startsOn), [jan(18)])
        XCTAssertEqual(plan.updates[0].entry.placeID, "sci")
        let entry = saved(plan, existing([2]))
        XCTAssertEqual(starts(entry, days: 28), changedStarts)
        XCTAssertEqual([entry.termStart, entry.termEnd], [date(2026, 9, 1), date(2027, 4, 9)])
    }

    // MARK: A class that gets another time later in the term

    /// Mondays at 9:00 until the 17th, at 10:00 after that.
    private var changedStarts: [Date] { [date(2027, 1, 4, 9), date(2027, 1, 11, 9), date(2027, 1, 18, 10), date(2027, 1, 25, 10)] }

    /// As a calendar has it after "this and all following events": a series that ends and one that starts.
    private func split(_ lastOld: Int = 17, _ firstNew: Int = 18, start: Int = 600) -> [ImportedClass] {
        var early = bio([2]), late = bio([2], start, end: start + 50)
        (early.firstDay, early.lastDay, early.seenDays) = (jan(4), jan(lastOld), [4, 11, 18, 25].filter { $0 <= lastOld }.map(jan))
        (late.firstDay, late.seenDays) = (jan(firstNew), [11, 18, 25].filter { $0 >= firstNew }.map(jan))
        return [early, late]
    }

    /// "Change mine" on everything that's asked.
    private func changingMine(_ review: ImportReview) throws -> ImportReview.Plan {
        var review = review
        for item in review.items where !item.isSkipped { review.change(item.id) { $0.decision = .replace } }
        return try XCTUnwrap(review.plan())
    }

    func testASplitSeriesOfASavedClassIsOneQuestion() throws {
        let old = existing([2])
        var review = review(split(), [old], looked: jan(4)...jan(31))
        XCTAssertEqual(review.items.map(\.match), [.duplicate(existingID: "bio"), .differs(existingID: "bio")], "it stops because of the change")
        XCTAssertNil(review.plan(), "asked first")
        XCTAssertEqual(review.items.flatMap { review.offDays($0).missing }, [])
        let id = review.items[1].id
        review.change(id) { $0.decision = .skip }
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())
        // Both: then the end of the first one is asked about after all.
        review.change(id) { $0.decision = .keepBoth }
        XCTAssertEqual(review.items[0].match, .differs(existingID: "bio"))

        review.change(id) { $0.decision = .replace }
        let plan = try XCTUnwrap(review.plan())
        XCTAssertEqual(plan.inserts, [])
        XCTAssertEqual(plan.updates.map(\.startsOn), [jan(18)])
        let entry = saved(plan, old)
        XCTAssertEqual(starts(entry, days: 28), changedStarts)
        // The past is as it was, with the same ids.
        let schedule = TimetableConversion.schedule(entries: [entry], places: [], preserving: Schedule(), calendar: calendar, now: now)
        XCTAssertEqual(schedule.occurrences(on: date(2026, 12, 14), calendar: calendar).map(\.id), ["bio#r0#d2:20261214"])
        XCTAssertEqual(schedule.occurrences(on: date(2026, 12, 14), calendar: calendar).map(\.start), [date(2026, 12, 14, 9)])
        XCTAssertEqual(TimetableConversion.termRanges(for: schedule, calendar: calendar).map(\.classID), ["bio"], "one class, one term")
    }

    func testImportingAChangedClassAgainChangesNothing() throws {
        let entry = saved(try changingMine(review(split(), [existing([2])], looked: jan(4)...jan(31))), existing([2]))
        let again = review(split(), [entry], looked: jan(4)...jan(31))
        XCTAssertEqual(again.items.map(\.isSkipped), [true, true])
        XCTAssertEqual(try XCTUnwrap(again.plan()), ImportReview.Plan())
        XCTAssertEqual(again.items.flatMap { again.offDays($0).missing }, [])
        // Days cancelled before and after it are marked on the one class.
        var cancelled = split()
        (cancelled[0].cancelledDays, cancelled[1].cancelledDays) = ([jan(11)], [jan(25)])
        let marks = try XCTUnwrap(review(cancelled, [entry], looked: jan(4)...jan(31)).plan()).marks
        XCTAssertEqual(marks.map(\.day), [jan(11), jan(25)])
        XCTAssertEqual(marks.map(\.classIDs), [["bio"], ["bio"]])
        // A picture of this week, and one of the weeks after.
        for start in [540, 600] {
            let picture = review([bio([2], start, end: start + 50)], [entry])
            XCTAssertEqual(try XCTUnwrap(picture.plan()), ImportReview.Plan(), "\(start)")
        }
        // Once the day has come, it's an ordinary class again.
        let later = date(2027, 1, 19, 8)
        XCTAssertEqual(TimetableConversion.periods(entry, now: later, calendar: calendar), [entry])
        var rest = split()[1]
        rest.firstDay = jan(25)
        XCTAssertEqual(try XCTUnwrap(review([rest], [entry], now: later).plan()), ImportReview.Plan())
    }

    func testAChangeThatIsMovedOrTakenBack() throws {
        let entry = saved(try changingMine(review(split(), [existing([2])], looked: jan(4)...jan(31))), existing([2]))
        // A week later than it was.
        let later = saved(try changingMine(review(split(24, 25), [entry], looked: jan(4)...jan(31))), entry)
        XCTAssertEqual(starts(later, days: 28), [date(2027, 1, 4, 9), date(2027, 1, 11, 9), date(2027, 1, 18, 9), date(2027, 1, 25, 10)])
        // A week sooner.
        let sooner = saved(try changingMine(review(split(10, 11), [entry], looked: jan(4)...jan(31))), entry)
        XCTAssertEqual(starts(sooner, days: 28), [date(2027, 1, 4, 9), date(2027, 1, 11, 10), date(2027, 1, 18, 10), date(2027, 1, 25, 10)])
        // The same day, another time.
        let other = saved(try changingMine(review(split(start: 700), [entry], looked: jan(4)...jan(31))), entry)
        XCTAssertEqual(starts(other, days: 28), [date(2027, 1, 4, 9), date(2027, 1, 11, 9), date(2027, 1, 18, 11, 40), date(2027, 1, 25, 11, 40)])
        // It stays at 9:00 after all.
        var usual = bio([2])
        (usual.firstDay, usual.seenDays) = (jan(4), [4, 11, 18, 25].map(jan))
        let back = saved(try changingMine(review([usual], [entry], looked: jan(4)...jan(31))), entry)
        XCTAssertEqual(starts(back, days: 28), [4, 11, 18, 25].map { date(2027, 1, $0, 9) })
        for e in [later, sooner, other, back] {
            let ids = TimetableConversion.allMeetings(e, calendar: calendar).map(\.id)
            XCTAssertEqual(Set(ids).count, ids.count)
            XCTAssertEqual(e.termEnd, date(2027, 4, 9))
        }
    }

    /// 9:00 until 31 January, 10:00 from 1 February.
    private func changingInFebruary() -> TimetableEntry {
        var edited = existing([2])
        (edited.startMinute, edited.endMinute) = (600, 650)
        return TimetableConversion.applyEdit(old: existing([2]), edited: edited, now: now, calendar: calendar, startingOn: date(2027, 2, 1))
    }

    /// Each class an event of its own, looked at for the first two weeks.
    private func twoWeeks(_ minute: Int, _ entry: TimetableEntry) -> ImportReview {
        let events = [4, 11].map { day -> CalendarEvent in
            let start = date(2027, 1, day, minute / 60, minute % 60)
            return CalendarEvent(title: "BIO 201", start: start, end: start.addingTimeInterval(3000))
        }
        let candidates = CalendarRepetition.candidates(events, in: DateInterval(start: date(2027, 1, 4), end: date(2027, 1, 18)), calendar: calendar)
        return review(candidates.flatMap(\.classes), [entry], looked: jan(4)...jan(17))
    }

    func testDatesThatEndBeforeTheChangeLeaveIt() throws {
        let entry = changingInFebruary()
        let same = twoWeeks(540, entry)
        XCTAssertEqual(same.items.map(\.isSkipped), [true], "nothing to ask: it wasn't looked at that far")
        XCTAssertEqual(try XCTUnwrap(same.plan()), ImportReview.Plan())

        // 9:30 these weeks: that changes, and what comes in February still comes.
        let half = saved(try changingMine(twoWeeks(570, entry)), entry)
        XCTAssertEqual(starts(half, days: 36), [4, 11, 18, 25].map { date(2027, 1, $0, 9, 30) } + [date(2027, 2, 1, 10), date(2027, 2, 8, 10)])
        XCTAssertEqual(half.termEnd, date(2027, 4, 9))
        // Already 10:00 these weeks.
        let sooner = saved(try changingMine(twoWeeks(600, entry)), entry)
        XCTAssertEqual(starts(sooner, days: 36), [4, 11, 18, 25].map { date(2027, 1, $0, 10) } + [date(2027, 2, 1, 10), date(2027, 2, 8, 10)])
    }

    // MARK: From the calendar to the saved class

    /// One series, days as numbers from 4 January 2027 on.
    private struct Row {
        var weekdays: Set<Int>
        var start: Int
        var from: Int
        var to: Int?
        var skipped: Set<Int> = []
        var cancelled: Set<Int> = []
        /// Not from a repeating event, whatever the rest is.
        var isSingle = false
    }

    private func day(number n: Int) -> CalendarDay {
        CalendarDay(calendar.date(byAdding: .day, value: n, to: date(2027, 1, 4))!, calendar: calendar)
    }

    /// What the app gets of these series: the events in the days that are looked at.
    private func looking(_ rows: [Row], from first: Int, days: Int, asRules: Bool, _ classes: [TimetableEntry], today: Int? = nil,
                         marked: [String: Set<CalendarDay>] = [:]) -> ImportReview {
        var events: [CalendarEvent] = []
        for row in rows {
            let until = row.to.map { day(number: $0).date(in: calendar)!.addingTimeInterval(86_000) }
            for n in first..<(first + days) where n >= row.from && n <= row.to ?? n && !row.skipped.contains(n) {
                let midnight = day(number: n).date(in: calendar)!
                guard row.weekdays.contains(calendar.component(.weekday, from: midnight)) else { continue }
                let start = calendar.date(bySettingHour: row.start / 60, minute: row.start % 60, second: 0, of: midnight)!
                events.append(CalendarEvent(title: "BIO 201", start: start, end: start.addingTimeInterval(3000), isCancelled: row.cancelled.contains(n),
                                            rule: asRules && !row.isSingle ? .weekly(1) : nil, ruleWeekdays: asRules && !row.isSingle ? row.weekdays : [],
                                            seriesEnd: asRules && !row.isSingle ? until : nil))
            }
        }
        let range = DateInterval(start: day(number: first).date(in: calendar)!, end: day(number: first + days).date(in: calendar)!)
        let candidates = CalendarRepetition.candidates(events, in: range, calendar: calendar)
        return review(candidates.flatMap(\.classes), classes, looked: day(number: first)...day(number: first + days - 1), marked: marked,
                      now: day(number: today ?? first).date(in: calendar)!.addingTimeInterval(6 * 3600))
    }

    /// Every class from day `first` on: its day and minute.
    private func all(_ entries: [TimetableEntry], from first: Int) -> [CalendarDay: [Int]] {
        let start = day(number: first).date(in: calendar)!
        let schedule = TimetableConversion.schedule(entries: entries, places: [], preserving: Schedule(), calendar: calendar, now: start)
        return Dictionary(grouping: schedule.occurrences(from: start, days: 130, calendar: calendar)) { CalendarDay($0.start, calendar: calendar) }
            .mapValues { $0.map(\.meeting.startMinute) }
    }

    private func all(_ lines: [ImportReview.Line]) -> [CalendarDay: [Int]] {
        var out: [CalendarDay: [Int]] = [:]
        for line in lines {
            var date = line.from
            while date <= line.to {
                let weekday = calendar.component(.weekday, from: date)
                if line.draft.weekdays.contains(weekday), let start = line.draft.times.start(on: weekday) { out[CalendarDay(date, calendar: calendar), default: []].append(start) }
                date = calendar.date(byAdding: .day, value: 1, to: date)!
            }
        }
        return out
    }

    /// Imports, answers "Change mine", and imports the same again. Returns the class after it.
    @discardableResult
    private func importTwice(_ rows: [Row], from first: Int, days: Int = 14, asRules: Bool, _ old: TimetableEntry, today: Int? = nil, _ why: String) throws -> TimetableEntry {
        let now = today ?? first, then = day(number: now).date(in: calendar)!.addingTimeInterval(6 * 3600)
        let review = looking(rows, from: first, days: days, asRules: asRules, [old], today: today)
        var answered = review
        // Seen once on a new weekday: only that day.
        for item in review.items where item.isLone {
            var draft = item.draft
            (draft.howOften, draft.dates) = (.exactDays, Set(item.source.seenDays))
            answered.answer(item.id, with: draft)
        }
        let plan = try changingMine(answered)
        let after = saved(plan, old, now: then), entries = [after] + plan.inserts.map(\.entry), kept = all([after], from: now), every = all(entries, from: now)
        for item in review.items {
            if let lines = review.timelines(item) { XCTAssertEqual(all(lines.after).filter { $0.key >= day(number: now) }, kept, "saved as shown: \(why)") }
            for seen in item.source.seenDays {
                XCTAssertEqual(every[seen], [item.source.times.start(on: seen.weekday(in: calendar))!], "\(seen) is in the calendar: \(why)")
            }
        }
        XCTAssertEqual(all([old], from: now - 14).filter { $0.key < day(number: first) }, all([after], from: now - 14).filter { $0.key < day(number: first) },
                       "the past, and days that weren't looked at: \(why)")
        // Saving marks the cancelled days too.
        var marked: [String: Set<CalendarDay>] = [:]
        for mark in plan.marks { for id in mark.classIDs { marked[id, default: []].insert(mark.day) } }
        for row in rows { for n in row.cancelled where n >= first && n < first + days && all([after], from: first)[day(number: n)] != nil {
            XCTAssertTrue(marked.values.contains { $0.contains(day(number: n)) }, "day \(n) is cancelled: \(why)")
        } }
        let again = looking(rows, from: first, days: days, asRules: asRules, entries, today: today, marked: marked)
        XCTAssertEqual(again.items.map(\.isSkipped), again.items.map { _ in true }, "nothing to ask again: \(why)")
        XCTAssertEqual(again.plan()?.isEmpty, true, "nothing to save again: \(why)")
        return after
    }

    func testTwoWeekdaysThatChangeAreBothThere() throws {
        // Mondays and Wednesdays, 9:00 until 17 January and 10:00 from the 18th.
        let rows = [Row(weekdays: [2, 4], start: 540, from: -60, to: 13), Row(weekdays: [2, 4], start: 600, from: 14, to: nil)]
        for first in 0...13 {
            for asRules in [true, false] {
                let after = try importTwice(rows, from: first, asRules: asRules, existing([2, 4]), "on day \(first), rules: \(asRules)")
                XCTAssertEqual(after.weekdays, [2, 4], "on day \(first), rules: \(asRules)")
            }
        }
    }

    func testTwoWeekdaysAsTwoSeriesAreBothThere() throws {
        // The same as two repeating events that say nothing about each other. On some days Wednesday isn't seen at its
        // new time yet: it stays, and changes with the next import.
        let rows = [Row(weekdays: [2], start: 540, from: -60, to: 13), Row(weekdays: [4], start: 540, from: -60, to: 13),
                    Row(weekdays: [2], start: 600, from: 14, to: nil), Row(weekdays: [4], start: 600, from: 14, to: nil)]
        for first in 1...13 {
            let after = try importTwice(rows, from: first, asRules: true, existing([2, 4]), "on day \(first)")
            XCTAssertEqual(after.weekdays, [2, 4], "on day \(first)")
            let later = try importTwice(rows, from: 14, asRules: true, after, "on day \(first), and on day 14")
            XCTAssertEqual([later.times.start(on: 2), later.times.start(on: 4)], [600, 600], "on day \(first)")
        }
    }

    func testOnlyWednesdayChanges() throws {
        let rows = [Row(weekdays: [2], start: 540, from: -60, to: nil), Row(weekdays: [4], start: 540, from: -60, to: 13), Row(weekdays: [4], start: 600, from: 14, to: nil)]
        for asRules in [true, false] {
            let after = try importTwice(rows, from: 2, days: 21, asRules: asRules, existing([2, 4]), "rules: \(asRules)")
            XCTAssertEqual(after.times.start(on: 2), 540)
            XCTAssertEqual(after.times.start(on: 4), 600)
        }
    }

    func testAPauseBeforeTheNewTimes() throws {
        // 9:00 until 17 January, nothing on the 18th, 10:00 from the 25th. Saved: 10:00 from the 18th.
        let old = saved(try changingMine(review(split(), [existing([2])], looked: jan(4)...jan(31))), existing([2]))
        let rows = [Row(weekdays: [2], start: 540, from: -60, to: 13), Row(weekdays: [2], start: 600, from: 21, to: nil)]
        let review = looking(rows, from: 0, days: 28, asRules: true, [old])
        let after = saved(try changingMine(review), old, now: day(number: 0).date(in: calendar)!.addingTimeInterval(6 * 3600))
        XCTAssertNil(all([after], from: 0)[jan(18)], "it isn't on, so it can't be missed")
        XCTAssertEqual(all([after], from: 0)[jan(25)], [600])
    }

    func testDaysBeforeTheOnesLookedAtStay() throws {
        // Wednesdays become Thursdays on day 20, a Sunday. Today is day 0; looked at from day 20 on.
        for asRules in [true, false] {
            let rows = [Row(weekdays: [4], start: 540, from: -60, to: 19), Row(weekdays: [5], start: 540, from: 20, to: nil)]
            let review = looking(rows, from: 20, days: 14, asRules: asRules, [existing([4])], today: 0)
            let days = all([saved(try changingMine(review), existing([4]))], from: 0).keys
            XCTAssertTrue(Set([2, 9, 16].map { day(number: $0) }).isSubset(of: days), "rules: \(asRules)")
        }
    }

    func testAMakeUpClassIsAskedAbout() throws {
        for asRules in [true, false] {
            let rows = [Row(weekdays: [2, 4], start: 540, from: -60, to: nil, cancelled: [7]), Row(weekdays: [5], start: 840, from: 10, to: 10, isSingle: true)]
            var review = looking(rows, from: 0, days: 14, asRules: asRules, [existing([2, 4])])
            let extra = try XCTUnwrap(review.items.first(where: \.isLone))
            XCTAssertEqual(extra.match, .new)
            XCTAssertTrue(review.asksHowOften(extra))
            XCTAssertEqual(review.items.filter { !$0.isLone }.map(\.isSkipped), [true], "Mondays didn't stop, one is cancelled")
            var draft = extra.draft
            (draft.howOften, draft.dates) = (.exactDays, [day(number: 10)])
            review.answer(extra.id, with: draft)
            let plan = try XCTUnwrap(review.plan())
            XCTAssertEqual(plan.updates, [])
            XCTAssertEqual(plan.inserts.map { classDays($0.entry) }, [[day(number: 10)]])
            XCTAssertEqual(plan.marks.map(\.day), [day(number: 7)])
        }
    }

    func testATemporaryTimeDoesNotEndTheClass() throws {
        // 9:00, two weeks at 10:00, and 9:00 again.
        let rows = [Row(weekdays: [2], start: 540, from: -60, to: 13), Row(weekdays: [2], start: 600, from: 14, to: 27), Row(weekdays: [2], start: 540, from: 28, to: nil)]
        for asRules in [true, false] {
            let after = try importTwice(rows, from: 0, days: 42, asRules: asRules, existing([2]), "rules: \(asRules)")
            let expected = [540, 540, 600, 600, 540, 540, 540]
            XCTAssertEqual((0..<7).map { all([after], from: 0)[day(number: $0 * 7)] ?? [] }, expected.map { [$0] })
            // Again, and only two weeks.
            let short = looking(rows, from: 0, days: 14, asRules: asRules, [after])
            XCTAssertEqual(short.items.map(\.isSkipped), [true])
            XCTAssertEqual(short.plan()?.isEmpty, true)
        }
    }

    func testAPictureLeavesAChangeThatStartsThisWeek() throws {
        // On Monday: Thursdays move from 9:00 to 10:00 this week. The picture has Mondays at 9:30, Thursdays as they were.
        let old = existing([2, 5])
        var edited = old
        edited.dayTimes = [5: DayTime(startMinute: 600, endMinute: 650)]
        let entry = TimetableConversion.applyEdit(old: old, edited: edited, now: now, calendar: calendar, startingOn: date(2027, 1, 6))
        var picture = bio([2, 5], 570, end: 620)
        picture.dayTimes = [5: DayTime(startMinute: 540, endMinute: 590)]
        let after = saved(try changingMine(review([picture], [entry])), entry)
        XCTAssertEqual(all([after], from: 0)[jan(7)], [600])
        XCTAssertEqual(all([after], from: 0)[jan(4)], [570])
    }

    func testAnEndCountsOnceTheDaysAfterItWereLookedAt() throws {
        // Monday 4 January, saved to April. The calendar has 9:00 until 17 January; from the 18th nobody has looked.
        let rows = [Row(weekdays: [2, 4], start: 540, from: -60, to: 13)]
        let short = looking(rows, from: 0, days: 14, asRules: true, [existing([2, 4])])
        XCTAssertEqual(short.items.map(\.isSkipped), [true], "nothing asked")
        XCTAssertEqual(try XCTUnwrap(short.plan()), ImportReview.Plan(), "nothing lost")
        XCTAssertNil(short.rowLastDay(short.items[0]), "and no word about an end")
        for days in [15, 17, 21] {
            let past = looking(rows, from: 0, days: days, asRules: true, [existing([2, 4])])
            XCTAssertEqual(past.items.map(\.match), [.differs(existingID: "bio")], "\(days) days")
            XCTAssertNotNil(past.endsSooner(past.items[0]), "\(days) days")
            XCTAssertEqual(past.rowLastDay(past.items[0]), date(2027, 1, 17))
            let after = saved(try changingMine(past), existing([2, 4]), now: date(2027, 1, 4, 6))
            XCTAssertEqual(all([after], from: 0).keys.max(), jan(13), "\(days) days")
        }
        // The new times are there: that's a change, not an end.
        let changed = rows + [Row(weekdays: [2, 4], start: 600, from: 14, to: nil)]
        for first in 0...13 {
            let after = try importTwice(changed, from: first, asRules: true, existing([2, 4]), "on day \(first)")
            XCTAssertEqual(after.termEnd, date(2027, 4, 9), "on day \(first)")
        }
    }

    func testWhatGoesIsSaid() throws {
        let stops = again([series(540, from: 4, until: 11)], changingInFebruary(), until: day(2, 7))
        let end = try XCTUnwrap(stops.endsSooner(stops.items[0]))
        XCTAssertEqual(end.nothing, jan(12)...day(2, 7))
        XCTAssertTrue(ClassText.endsSooner(end.last, end.nothing, calendar: calendar).hasSuffix("Your classes after that go too."))
    }

    func testALaterPartGoesToTheClassWithItsTimes() throws {
        // Two saved classes with one name; reading week splits the lecture in two.
        var lecture = existing([2], start: 540), tutorial = existing([5], start: 840)
        (lecture.id, tutorial.id) = ("lecture", "tutorial")
        let rows = [Row(weekdays: [2], start: 540, from: -60, to: 6), Row(weekdays: [2], start: 540, from: 14, to: nil), Row(weekdays: [5], start: 840, from: -60, to: nil)]
        let review = looking(rows, from: 0, days: 28, asRules: true, [tutorial, lecture])
        for item in review.items { XCTAssertEqual(item.existingID, item.draft.weekdays == [5] ? "tutorial" : "lecture") }
    }

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// Any class on one or two weekdays, and any change of it, all the way: what is shown is saved, what is in the
    /// calendar is there, the past stays, and the same calendar asks nothing more.
    func testAnyChangeFromTheCalendarToTheSavedClass() throws {
        var random = Random(state: 11)
        let times = [540, 600, 660]
        for round in 0..<180 {
            let weekdays = Array(Set((0...Int.random(in: 0...1, using: &random)).map { _ in Int.random(in: 2...6, using: &random) })).sorted()
            let old = times.randomElement(using: &random)!, new = times.randomElement(using: &random)!
            let change = Int.random(in: 1...30, using: &random), first = Int.random(in: 0...6, using: &random)
            let asRules = Bool.random(using: &random)
            // All of its weekdays change, or one of them, as one series or one for each weekday.
            let changing = Bool.random(using: &random) ? Set(weekdays) : [weekdays[0]], staying = Set(weekdays).subtracting(changing)
            let free = [2, 3, 4, 5, 6].filter { !weekdays.contains($0) }.randomElement(using: &random)!
            let back = change + 14, off = Int.random(in: first...(first + 13), using: &random), kind = round % 9
            // Another time, only for two weeks, a pause, the end, another weekday; and days off, cancelled, or an extra class.
            var parts: [(weekdays: Set<Int>, start: Int, from: Int, to: Int?)] = [(changing, old, -60, change - 1)]
            switch kind {
            case 0, 1, 2: parts.append((changing, new, change, nil))
            case 3:
                parts.append((changing, new, change, back - 1))
                parts.append((changing, old, back, nil))
            case 4: parts.append((changing, new, back, nil))
            case 5: break
            case 6: parts.append(([free], new, change, nil))
            default: parts = [(changing, old, -60, nil)]
            }
            if !staying.isEmpty { parts.append((staying, old, -60, nil)) }
            let together = Bool.random(using: &random)
            var rows: [Row] = []
            for part in parts {
                let each: [Set<Int>] = together ? [part.weekdays] : part.weekdays.sorted().map { Set([$0]) }
                rows += each.map { Row(weekdays: $0, start: part.start, from: part.from, to: part.to) }
            }
            if kind == 1 || kind == 7 { for i in rows.indices { rows[i].skipped = [off] } }
            if kind == 2 || kind == 8 { for i in rows.indices { rows[i].cancelled = [off] } }
            if kind == 8 { rows.append(Row(weekdays: [free], start: 840, from: off, to: off + 6, isSingle: true)) }
            var entry = existing(weekdays, start: old)
            // Sometimes with a change saved already: the same one, or another day.
            if Bool.random(using: &random) {
                var edited = entry
                (edited.startMinute, edited.endMinute) = (new, new + 50)
                let starts = day(number: Bool.random(using: &random) ? change : Int.random(in: 8...40, using: &random)).date(in: calendar)!
                entry = TimetableConversion.applyEdit(old: entry, edited: edited, now: date(2027, 1, 4, 6), calendar: calendar, startingOn: starts)
            }
            // Nothing of it in these days: nothing to import.
            guard !looking(rows, from: first, days: 14, asRules: asRules, [entry]).items.filter({ !$0.isLone }).isEmpty else { continue }
            // Sometimes looked at from a later day than today.
            let today = round % 4 == 0 && first > 0 ? 0 : nil
            try importTwice(rows, from: first, asRules: asRules, entry, today: today, "round \(round): \(rows), from day \(first), rules: \(asRules)")
        }
    }

    func testAPictureOfTheseWeeksLeavesTheChange() throws {
        let entry = changingInFebruary()
        let after = saved(try changingMine(review([bio([2], 570, end: 620)], [entry])), entry)
        XCTAssertEqual(starts(after, days: 36), [4, 11, 18, 25].map { date(2027, 1, $0, 9, 30) } + [date(2027, 2, 1, 10), date(2027, 2, 8, 10)])
    }

    func testBothTimesOfASplitSeriesAreNew() throws {
        // 9:30 from now on, and 10:00 from the 18th.
        var found = split()
        (found[0].startMinute, found[0].endMinute) = (570, 620)
        var review = review(found, [existing([2])], looked: jan(4)...jan(31))
        XCTAssertEqual(review.items.map(\.isSkipped), [true, false], "one question for both")
        XCTAssertEqual(review.items[0].partOf, review.items[1].id)
        let half = date(2027, 1, 4, 9, 30), next = date(2027, 1, 11, 9, 30)
        XCTAssertEqual(starts(saved(try changingMine(review), existing([2])), days: 28), [half, next] + changedStarts[2...])
        review.change(review.items[1].id) { $0.decision = .skip }
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())
        // What can't be saved yet is said, also of the first one.
        found[0].endMinute = nil
        let open = self.review(found, [existing([2])], looked: jan(4)...jan(31))
        XCTAssertEqual(open.withoutEnd.count, 1)
        XCTAssertNotNil(open.problem(open.items[0]))
    }

    /// Imported on 4 January with the usual two weeks.
    private func again(_ found: [ImportedClass], _ entry: TimetableEntry, until: CalendarDay? = nil) -> ImportReview {
        review(found, [entry], looked: jan(4)...(until ?? jan(17)))
    }

    private func series(_ start: Int, from: Int, until: Int?) -> ImportedClass {
        var c = bio([2], start, end: start + 50)
        c.firstDay = jan(from)
        c.lastDay = until.map(jan)
        c.seenDays = [4, 11].filter { $0 >= from && $0 <= until ?? 17 }.map(jan)
        return c
    }

    func testAChangeThatIsPutOffBeyondTheDaysLookedAt() throws {
        let entry = saved(try changingMine(review(split(), [existing([2])], looked: jan(4)...jan(31))), existing([2]))
        let putOff = again([series(540, from: 4, until: 24)], entry)
        let lines = try XCTUnwrap(putOff.timelines(putOff.items[0]))
        XCTAssertEqual(lines.yours.map(\.to), [date(2027, 1, 17), date(2027, 4, 9)])
        XCTAssertEqual(lines.after.map(\.to), [date(2027, 1, 24), date(2027, 4, 9)])
        XCTAssertFalse(putOff.canKeepBoth(putOff.items[0]))
        let after = saved(try changingMine(putOff), entry)
        XCTAssertEqual(starts(after, days: 28), [4, 11, 18].map { date(2027, 1, $0, 9) } + [date(2027, 1, 25, 10)])
        XCTAssertEqual(after.termEnd, date(2027, 4, 9))
    }

    func testAChangeThatComesSoonerIsSavedOnce() throws {
        let entry = changingInFebruary()
        let plan = try changingMine(again([series(540, from: 4, until: 10), series(600, from: 11, until: nil)], entry))
        XCTAssertEqual(plan.updates.map(\.startsOn), [jan(11)], "one change, not one for January and one for February")
        let after = saved(plan, entry)
        XCTAssertEqual(starts(after, days: 36), [date(2027, 1, 4, 9)] + [11, 18, 25].map { date(2027, 1, $0, 10) } + [date(2027, 2, 1, 10), date(2027, 2, 8, 10)])
        XCTAssertEqual(ClassNowText(after, at: now, calendar: calendar) { _ in nil }.changesOn.map { CalendarDay($0, calendar: calendar) }, jan(11))
        // 11:00 instead of 10:00, in its own form: all of them.
        var edited = after
        (edited.startMinute, edited.endMinute) = (660, 710)
        let late = TimetableConversion.applyEdit(old: after, edited: edited, now: now, calendar: calendar)
        XCTAssertEqual(starts(late, days: 36), [date(2027, 1, 4, 9)] + [11, 18, 25].map { date(2027, 1, $0, 11) } + [date(2027, 2, 1, 11), date(2027, 2, 8, 11)])
        // And nothing to ask the next time.
        XCTAssertEqual(try XCTUnwrap(again([series(540, from: 4, until: 10), series(600, from: 11, until: nil)], after).plan()), ImportReview.Plan())
    }

    func testAClassThatStopsBeforeItsChange() throws {
        let entry = changingInFebruary(), stops = series(540, from: 4, until: 20)
        let all = again([stops], entry, until: day(4, 30))
        let lines = try XCTUnwrap(all.timelines(all.items[0]))
        XCTAssertEqual(lines.after.map(\.to), [date(2027, 1, 20)])
        let text = ClassText.timeline(lines.after, now: now, calendar: calendar)
        XCTAssertTrue(text.hasSuffix("until \(ClassText.date(date(2027, 1, 20)))"), "said before they tap: \(text)")
        let after = saved(try changingMine(all), entry)
        XCTAssertEqual(starts(after, days: 120), [4, 11, 18].map { date(2027, 1, $0, 9) })
        // Two weeks say nothing about what comes after the 20th.
        let short = again([stops], entry)
        XCTAssertEqual(short.items.map(\.isSkipped), [true])
        XCTAssertEqual(try XCTUnwrap(short.plan()), ImportReview.Plan())
    }

    func testACalendarThatListsEachClassSaysItToo() throws {
        // No series, only events: nobody says that 9:00 stops, but there are no more of them.
        let events = [(4, 9), (11, 9), (18, 10), (25, 10)].map { day, hour -> CalendarEvent in
            let start = date(2027, 1, day, hour)
            return CalendarEvent(title: "BIO 201", start: start, end: start.addingTimeInterval(3000))
        }
        let candidates = CalendarRepetition.candidates(events, in: DateInterval(start: date(2027, 1, 4), end: date(2027, 2, 1)), calendar: calendar)
        let review = review(candidates.flatMap(\.classes), [existing([2])], looked: jan(4)...jan(31))
        XCTAssertEqual(review.items.map(\.match), [.duplicate(existingID: "bio"), .differs(existingID: "bio")])
        let plan = try changingMine(review)
        XCTAssertEqual(plan.inserts, [])
        XCTAssertEqual(starts(saved(plan, existing([2])), days: 28), changedStarts)
    }

    func testAChangeToAnotherWeekday() throws {
        var found = split()
        found[1].weekdays = [3]
        (found[1].firstDay, found[1].seenDays) = (jan(19), [jan(19), jan(26)])
        let plan = try changingMine(review(found, [existing([2])], looked: jan(4)...jan(31)))
        XCTAssertEqual(plan.inserts, [])
        XCTAssertEqual(classDays(saved(plan, existing([2])), days: 28), [jan(4), jan(11), jan(19), jan(26)], "Mondays stop on the 17th")
        // After a week without: Mondays stopped, so there is nothing to ask about them.
        (found[1].firstDay, found[1].seenDays) = (jan(26), [jan(26)])
        var pause = review(found, [existing([2])], looked: jan(4)...jan(31))
        pause.change(pause.items[1].id) { $0.decision = .replace }
        XCTAssertEqual(pause.items.flatMap { pause.offDays($0).missing }, [])
        XCTAssertEqual(classDays(saved(try XCTUnwrap(pause.plan()), existing([2])), days: 28), [jan(4), jan(11), jan(26)])
    }

    func testASecondClassWithItsOwnNameIsNew() {
        var lab = bio([5], 870, end: 990)
        lab.name = "BIO 201 lab"
        let review = review([bio(), lab], [existing()])
        XCTAssertEqual(review.items.map(\.match), [.duplicate(existingID: "bio"), .new])
        XCTAssertEqual(review.plan()?.inserts.count, 1)
    }

    // MARK: Another time on some days

    /// Tuesdays 8:30 to 9:20 and Fridays 9:30 to 10:20.
    private var tuesdayAndFriday: [ImportedClass] { [bio([3], 510, end: 560), bio([6], 570, end: 620)] }

    private func starts(_ entry: TimetableEntry, days: Int = 7) -> [Date] {
        TimetableConversion.schedule(entries: [entry], places: [], preserving: Schedule(), calendar: calendar, now: now)
            .occurrences(from: now, days: days, calendar: calendar).map(\.start)
    }

    func testOneClassWithTwoTimesIsOneClass() throws {
        var review = review(tuesdayAndFriday)
        review.setTerm(end: date(2027, 4, 9))
        XCTAssertEqual(review.items.count, 1)
        let entry = try XCTUnwrap(review.plan(makeID: { "new" })).inserts[0].entry
        XCTAssertEqual(entry.weekdays, [3, 6])
        XCTAssertEqual(starts(entry), [date(2027, 1, 5, 8, 30), date(2027, 1, 8, 9, 30)])
        // Importing it again finds it.
        let again = self.review(tuesdayAndFriday, [entry])
        XCTAssertEqual(again.items.map(\.match), [.duplicate(existingID: "new")])
        XCTAssertEqual(try XCTUnwrap(again.plan()), ImportReview.Plan())
    }

    func testTwoTimesInACalendarAreOneClass() throws {
        let events: [Event] = [("BIO 201", 5, 8, nil), ("BIO 201", 8, 10, nil), ("BIO 201", 12, 8, nil), ("BIO 201", 15, 10, nil)]
        var review = fromCalendar(events, weeks: 2)
        review.setTerm(end: date(2027, 4, 9))
        XCTAssertEqual(review.items.count, 1)
        let entry = try XCTUnwrap(review.plan()).inserts[0].entry
        XCTAssertEqual(starts(entry), [date(2027, 1, 5, 8), date(2027, 1, 8, 10)])
    }

    func testALectureAndALabCanBeKeptApart() throws {
        var review = review(tuesdayAndFriday)
        review.setTerm(end: date(2027, 4, 9))
        XCTAssertEqual(review.items[0].joined.count, 2)
        review.keepApart(review.items[0].id)
        XCTAssertEqual(review.items.map(\.draft.weekdays), [[3], [6]])
        XCTAssertEqual(Set(review.items.map(\.id)).count, 2)
        XCTAssertEqual(review.items.flatMap(\.joined), [])
        let entries = try XCTUnwrap(review.plan()).inserts.map(\.entry)
        XCTAssertEqual(entries.map(\.startMinute), [510, 570])
        XCTAssertEqual(entries.map(\.termEnd), [date(2027, 4, 9), date(2027, 4, 9)])
        // One with a single time was never joined.
        XCTAssertEqual(self.review([bio()]).items[0].joined, [])
    }

    /// Saved as one class: Tuesdays 8:30 and Fridays 9:30.
    private var savedAsOne: TimetableEntry {
        var entry = existing([3, 6], start: 510)
        entry.dayTimes = [6: DayTime(startMinute: 570, endMinute: 620)]
        return entry
    }

    private func keptApart(_ classes: [ImportedClass], _ saved: TimetableEntry) -> ImportReview {
        var review = review(classes, [saved])
        XCTAssertEqual(review.items.count, 1)
        XCTAssertTrue(review.canKeepApart(review.items[0]))
        review.keepApart(review.items[0].id)
        return review
    }

    func testKeepingApartASavedLectureAndANewLab() throws {
        for lab in [6, 2] {   // after the lecture in the week, and before it
            var review = keptApart([bio([3], 510, end: 560), bio([lab], 570, end: 620)], existing([3], start: 510))
            let lecture = try XCTUnwrap(review.items.first { $0.draft.weekdays == [3] }), new = try XCTUnwrap(review.items.first { $0.draft.weekdays == [lab] })
            XCTAssertEqual(lecture.match, .duplicate(existingID: "bio"))
            XCTAssertEqual(new.match, .new)
            let plan = try XCTUnwrap(review.plan())
            XCTAssertEqual(plan.updates, [])
            XCTAssertEqual(plan.inserts.map(\.entry.weekdays), [[lab]])

            // The lecture has another time too: that's asked, and only that.
            review = keptApart([bio([3], 520, end: 570), bio([lab], 570, end: 620)], existing([3], start: 510))
            let changed = try XCTUnwrap(review.items.first { $0.draft.weekdays == [3] })
            XCTAssertEqual(changed.match, .differs(existingID: "bio"))
            XCTAssertNil(review.plan())
            review.change(changed.id) { $0.decision = .replace }
            let both = try XCTUnwrap(review.plan())
            XCTAssertEqual(both.updates.map(\.entry.id), ["bio"])
            XCTAssertEqual(both.updates.map(\.entry.startMinute), [520])
            XCTAssertEqual(both.inserts.map(\.entry.weekdays), [[lab]])
        }
    }

    func testWhatIsSavedAsOneStaysOne() throws {
        // Friday is at 14:00 now; then on another day; then both days changed.
        let changes: [([ImportedClass], [Date])] = [
            ([bio([3], 510, end: 560), bio([6], 840, end: 890)], [date(2027, 1, 5, 8, 30), date(2027, 1, 8, 14)]),
            ([bio([3], 510, end: 560), bio([4], 570, end: 620)], [date(2027, 1, 5, 8, 30), date(2027, 1, 6, 9, 30)]),
            ([bio([3], 520, end: 570), bio([6], 840, end: 890)], [date(2027, 1, 5, 8, 40), date(2027, 1, 8, 14)]),
        ]
        for (found, after) in changes {
            var review = review(found, [savedAsOne])
            XCTAssertEqual(review.items.map(\.match), [.differs(existingID: "bio")])
            let id = review.items[0].id
            XCTAssertFalse(review.canKeepApart(review.items[0]))
            review.keepApart(id)
            XCTAssertEqual(review.items.count, 1)
            XCTAssertNil(review.plan(), "asked first")
            review.change(id) { $0.decision = .skip }
            XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan(), "no second Friday")
            review.change(id) { $0.decision = .replace }
            let plan = try XCTUnwrap(review.plan())
            XCTAssertEqual(plan.inserts, [])
            XCTAssertEqual(plan.updates.map(\.entry.id), ["bio"])
            XCTAssertEqual(starts(plan.updates[0].entry), after)
        }
        // Saved with one time for both days: the same.
        let sameTime = review([bio([3], 510, end: 560), bio([6], 840, end: 890)], [existing([3, 6], start: 510)])
        XCTAssertFalse(sameTime.canKeepApart(sameTime.items[0]))
        // An old class of an earlier term says nothing.
        var old = savedAsOne
        old.termEnd = date(2026, 12, 18)
        let new = review([bio([3], 510, end: 560), bio([6], 840, end: 890)], [old])
        XCTAssertTrue(new.canKeepApart(new.items[0]))
    }

    func testANewLabNextToALectureWithTwoTimes() throws {
        // Saved with two times; the calendar also has a lab on Mondays with the same name.
        let lab = bio([2], 840, end: 890)
        var review = review(tuesdayAndFriday + [lab], [savedAsOne])
        XCTAssertEqual(review.items.count, 1)
        XCTAssertTrue(review.canKeepApart(review.items[0]))
        review.keepApart(review.items[0].id)
        XCTAssertEqual(Set(review.items.map(\.draft.weekdays)), [[2], [3, 6]], "what is saved as one stays one")
        XCTAssertFalse(review.items.contains { review.canKeepApart($0) })
        let plan = try XCTUnwrap(review.plan(makeID: { "lab" }))
        XCTAssertEqual(plan.updates, [])
        XCTAssertEqual(plan.inserts.map(\.entry.weekdays), [[2]])
        // And the next time nothing is asked.
        let again = self.review(tuesdayAndFriday + [lab], [savedAsOne, plan.inserts[0].entry])
        XCTAssertEqual(try XCTUnwrap(again.plan()), ImportReview.Plan())
    }

    func testWhatIsSaidAfterSaving() throws {
        var chem = bio([2], 900, end: 950)
        chem.name = "CHEM 110"
        var review = review(tuesdayAndFriday + [chem])
        review.setTerm(end: date(2027, 4, 9))
        XCTAssertEqual(try XCTUnwrap(review.plan()).doneText, "2 classes added")
        XCTAssertEqual(ImportReview.Plan(removals: ["bio"]).doneText, "Timetable changed")
    }

    func testClassesWithExactDaysSavedApartStayApart() throws {
        func dates(_ c: ImportedClass, _ days: [Int]) -> ImportedClass {
            var c = c
            c.recurrence = .exactDates(days.map(jan))
            (c.firstDay, c.seenDays) = (jan(days[0]), days.map(jan))
            return c
        }
        let found = [dates(tuesdayAndFriday[0], [5, 19]), dates(tuesdayAndFriday[1], [8, 22])]
        XCTAssertEqual(review(found).items.count, 1)
        var tuesday = existing([3], start: 510), friday = existing([6], start: 570)
        (tuesday.id, friday.id) = ("tue", "fri")
        (tuesday.recurrence, friday.recurrence) = (.exactDates([jan(5), jan(19)]), .exactDates([jan(8), jan(22)]))
        XCTAssertEqual(review(found, [tuesday, friday]).items.map(\.match), [.duplicate(existingID: "tue"), .duplicate(existingID: "fri")])
        // A day that was added for a move isn't a class of its own.
        let link = FollowedMove(classID: "tue", from: jan(12), usualStart: 510, to: jan(8), startMinute: 570, endMinute: 620, addedID: "fri")
        XCTAssertEqual(review(tuesdayAndFriday, [existing([3], start: 510), friday], followed: [link]).items.count, 1)
    }

    func testClassesSavedApartStayApart() throws {
        // Imported before this was one class.
        var tuesday = existing([3], start: 510), friday = existing([6], start: 570)
        (tuesday.id, friday.id) = ("tue", "fri")
        let review = review(tuesdayAndFriday, [tuesday, friday])
        XCTAssertEqual(review.items.map(\.match), [.duplicate(existingID: "tue"), .duplicate(existingID: "fri")])
        XCTAssertEqual(try XCTUnwrap(review.plan()), ImportReview.Plan())
    }

    func testAnotherDayAtAnotherTimeOfASavedClassIsAsked() throws {
        var review = review(tuesdayAndFriday, [existing([3], start: 510)])
        XCTAssertEqual(review.items.map(\.match), [.differs(existingID: "bio")])
        XCTAssertNil(review.plan(), "never changed without asking")
        review.change(review.items[0].id) { $0.decision = .replace }
        let plan = try XCTUnwrap(review.plan())
        XCTAssertEqual(plan.inserts, [])
        XCTAssertEqual(plan.updates.map(\.entry.id), ["bio"])
        XCTAssertEqual(starts(plan.updates[0].entry), [date(2027, 1, 5, 8, 30), date(2027, 1, 8, 9, 30)])
    }

    func testAMissingEndOnOneDayIsAsked() throws {
        var review = review([bio([3], 510, end: 560), bio([6], 570, end: nil)])
        review.setTerm(end: date(2027, 4, 9))
        XCTAssertEqual(review.items.count, 1)
        XCTAssertNil(review.plan())
        XCTAssertEqual(review.withoutEnd.count, 1)
        review.setLength(75)
        let times = try XCTUnwrap(review.plan()).inserts[0].entry.times
        XCTAssertEqual([times.end(on: 3), times.end(on: 6)], [560, 645], "the one that was known stays")
    }

    func testACancelledDayIsLookedAtAtItsOwnTime() {
        var friday = bio([6], 570, end: 620), tuesday = bio([3], 510, end: 560)
        (tuesday.firstDay, friday.firstDay) = (jan(5), jan(8))
        friday.cancelledDays = [jan(8)]
        // Friday at 9:25: over by Tuesday's time, not by Friday's.
        let before = review([tuesday, friday], now: date(2027, 1, 8, 9, 25))
        XCTAssertEqual(before.items.count, 1)
        XCTAssertEqual(before.offDays(before.items[0]).cancelled, [jan(8)])
        let after = review([tuesday, friday], now: date(2027, 1, 8, 10, 25))
        XCTAssertEqual(after.offDays(after.items[0]).cancelled, [])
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

    // MARK: One question at a time

    /// Nothing unsure is saved, and without a question nothing is in the way of saving.
    private func assertAsksWhatItNeeds(_ review: ImportReview, file: StaticString = #filePath, line: UInt = #line) {
        if review.questions.isEmpty { XCTAssertNil(review.firstProblem, file: file, line: line) }
        if review.firstProblem != nil { XCTAssertFalse(review.questions.isEmpty, file: file, line: line) }
    }

    func testNothingIsAskedWhenItsAllSure() {
        var c = bio()
        (c.firstDay, c.lastDay) = (jan(4), day(4, 9))
        let review = review([c])
        XCTAssertEqual(review.questions, [])
        XCTAssertNotNil(review.plan())
        XCTAssertEqual(self.review([]).questions, [], "nothing found, nothing to ask")
    }

    func testThePictureAsksHowOftenThenTheTerm() throws {
        var lab = bio([5], 870, end: 980, recurrence: nil)
        (lab.id, lab.name) = ("lab", "CHEM 110 Lab")
        var review = review([bio(), lab])
        let id = try XCTUnwrap(review.items.first { $0.draft.name == "CHEM 110 Lab" }?.id)
        XCTAssertEqual(review.questions, [.howOften(id), .term(first: true, last: true)])
        XCTAssertEqual(ImportReview.classCount(review.questions), 1)

        // A picture shows one week: which one is next has to be asked too.
        review.setHowOften(id, .everyTwoWeeks)
        XCTAssertEqual(review.questions.first, .howOften(id))
        let item = try XCTUnwrap(review.item(id))
        XCTAssertTrue(review.asksWhichWeek(item))
        XCTAssertEqual(review.weekChoices(item), [jan(7), jan(14)])
        review.setNextDay(id, jan(14))
        XCTAssertEqual(review.questions, [.term(first: true, last: true)])
        XCTAssertEqual(ImportReview.classCount(review.questions), 0)

        // The days of the term are only right once they are confirmed.
        review.setTerm(end: date(2027, 4, 9))
        XCTAssertEqual(review.questions, [.term(first: true, last: true)])
        review.settle(.term(first: true, last: true))
        XCTAssertEqual(review.questions, [])
        let plan = try XCTUnwrap(review.plan())
        let saved = try XCTUnwrap(plan.inserts.first { $0.entry.name == "CHEM 110 Lab" })
        XCTAssertEqual(classDays(saved.entry, days: 28), [jan(14), jan(28)])
        review.askTermAgain()
        XCTAssertEqual(review.questions, [.term(first: true, last: true)])
    }

    func testAClassSeenOnADayNeedsOneAnswerForEveryOther() throws {
        var lab = bio([5], 870, end: 980, recurrence: nil)
        (lab.seenDays, lab.firstDay, lab.lastDay) = ([jan(7), jan(21)], jan(7), day(4, 9))
        var review = review([lab], looked: jan(4)...jan(31))
        let item = review.items[0]
        XCTAssertEqual(review.questions, [.howOften(item.id)])
        XCTAssertEqual(review.howOftenDoubt(item), .thisMonth(times: 2))
        review.setHowOften(item.id, .everyTwoWeeks)
        XCTAssertEqual(review.questions, [])
        XCTAssertEqual(classDays(try XCTUnwrap(review.plan()).inserts[0].entry, days: 28), [jan(7), jan(21)])
    }

    func testTheExactDaysAreAnAnswer() {
        var review = review([bio([5], recurrence: nil)])
        review.setDays(review.items[0].id, [])
        XCTAssertEqual(review.questions.first, .howOften(review.items[0].id), "no day is no answer")
        review.setDays(review.items[0].id, [jan(7), jan(28)])
        XCTAssertEqual(review.questions, [], "and it needs no term")
        XCTAssertNotNil(review.plan())
    }

    func testTheSameDoubtIsOneQuestion() throws {
        var a = bio(), b = bio([3], 700, end: 750), c = bio([5], 800, end: 850)
        (b.name, c.name) = ("ECON 101", "ARTH 210")
        (a.notes, b.notes, c.notes) = ([.amOrPm], [.amOrPm], [.tookAsRoom("HIST 140")])
        var review = review([a, b, c])
        let checks = review.questions.filter { if case .check = $0 { return true } else { return false } }
        XCTAssertEqual(checks.map { Set($0.itemIDs) }, [["1", "2"], ["3"]])
        XCTAssertEqual(ImportReview.classCount(review.questions), 3)
        review.confirm(["1", "2"])
        XCTAssertEqual(review.questions, [.check(["3"]), .term(first: true, last: true)])
        let changed = try XCTUnwrap(review.item("3")).draft
        review.update("3", to: changed)
        XCTAssertEqual(review.questions, [.term(first: true, last: true)], "changing it by hand is an answer too")
    }

    func testIsItAClassIsAsked() {
        var c = bio()
        c.notes = [.maybeNotAClass]
        var review = review([c])
        XCTAssertEqual(review.questions.first, .isClass(review.items[0].id))
        review.confirmClass(review.items[0].id)
        XCTAssertEqual(review.questions, [.term(first: true, last: true)])
    }

    func testWhatCouldntBeReadIsAskedAndTheEndOnlyOnce() {
        var nameless = bio(), noDay = bio([], 700, end: 750), noEnd = bio([5], 800, end: nil), noEndToo = bio([6], 800, end: nil)
        // In the order of the week, the one without a day last.
        (nameless.name, noDay.name, noEnd.name, noEndToo.name) = ("", "ECON 101", "ARTH 210", "HIST 140")
        var review = review([nameless, noDay, noEnd, noEndToo])
        XCTAssertEqual(Set(review.questions), [.gap("1"), .gap("4"), .length(review.withoutEnd.map(\.id)), .term(first: true, last: true)])
        XCTAssertEqual(Set(review.withoutEnd.map(\.id)), ["2", "3"])
        assertAsksWhatItNeeds(review)
        review.setLength(50)
        XCTAssertEqual(Set(review.questions), [.gap("1"), .gap("4"), .term(first: true, last: true)])
    }

    func testAClassWithoutADayIsNeverDropped() throws {
        var econ = bio([], 700, end: 750)
        econ.name = "ECON 101"
        // A new one, one that's saved already, and a second time of a class that's saved already.
        let cases: [(noDay: ImportedClass, saved: [TimetableEntry])] = [(econ, []), (bio([], 700, end: 750), [existing()]), (bio([]), [existing()])]
        for (noDay, known) in cases {
            for others in [[], [bio()]] {
                var review = review(others + [noDay], known)
                review.setTerm(end: date(2027, 4, 9))
                let item = try XCTUnwrap(review.items.first { $0.draft.weekdays.isEmpty })
                XCTAssertTrue(review.questions.contains(.gap(item.id)))
                XCTAssertEqual(review.problem(item), "Pick at least one weekday.")
                XCTAssertNil(review.plan(), "nothing is saved while its day is missing")
                review.change(item.id) { $0.draft.weekdays = [3] }
                XCTAssertFalse(review.questions.contains(.gap(item.id)))
            }
        }
    }

    /// A saved class with a change still to come is compared as a whole. What has no day would add nothing to
    /// that, and count as already there.
    func testAClassWithoutADayIsAskedAboutNextToAComingChange() throws {
        var review = review([bio([])], [changingInFebruary()])
        let item = try XCTUnwrap(review.items.first)
        XCTAssertEqual(item.existingID, "bio", "it belongs to the saved one")
        XCTAssertFalse(item.isSkipped, "not counted as already there")
        XCTAssertFalse(review.isTogether(item))
        XCTAssertTrue(review.questions.contains(.gap(item.id)))
        XCTAssertEqual(review.problem(item), "Pick at least one weekday.")
        XCTAssertNil(review.plan(), "nothing is saved while its day is missing")
        review.change(item.id) { $0.draft.weekdays = [5] }
        XCTAssertFalse(review.questions.contains(.gap(item.id)))
        XCTAssertTrue(review.isTogether(try XCTUnwrap(review.item(item.id))), "with its day it's compared like any other")
    }

    func testTheSavedClassIsAskedAboutUntilItsDecided() {
        var review = review([bio([2, 4], 600, end: 650)], [existing()])
        let id = review.items[0].id
        XCTAssertEqual(review.questions.first, .have(id))
        review.change(id) { $0.decision = .skip }
        XCTAssertEqual(review.questions, [], "ours stays, so the term isn't needed")
        XCTAssertEqual(review.plan()?.isEmpty, true)
    }

    func testAClashIsAskedAbout() {
        var other = bio()
        other.name = "ECON 101"
        var review = review([other], [existing()])
        let id = review.items[0].id
        XCTAssertEqual(review.questions.first, .clash(id))
        review.change(id) { $0.keepsClash = true }
        XCTAssertFalse(review.questions.contains(.clash(id)))
        assertAsksWhatItNeeds(review)
    }

    func testCancelledDaysAreAskedAboutBeforeTheCrewsSeeThem() throws {
        for marks in [true, false] {
            var c = bio()
            (c.firstDay, c.lastDay, c.cancelledDays) = (jan(4), day(4, 9), [jan(11)])
            var review = review([c])
            let question = ImportReview.Question.cancelled(review.items[0].id, [jan(11)])
            XCTAssertEqual(review.questions, [question])
            review.markDays(question, marks)
            XCTAssertEqual(review.questions, [])
            XCTAssertEqual(try XCTUnwrap(review.plan()).marks.map(\.day), marks ? [jan(11)] : [])
        }
    }

    func testWhatWasLeftOutAndNotPlacedIsNeverDroppedWithoutAWord() {
        var exam = bio(), dropped = bio([6])
        (exam.id, exam.name, exam.notes) = ("exam", "MATH exam", [.notAClass])
        (dropped.id, dropped.name, dropped.notes) = ("dropped", "ARTH 210", [.cancelled])
        var result = TimetableImportResult(classes: [], lookedAt: nil)
        (result.leftOut, result.unplaced) = ([exam, dropped], ["PHYS 1", "PHYS 2"])
        var review = ImportReview(result: result, existing: [], now: now, calendar: calendar)
        XCTAssertEqual(review.questions, [.leftOut(["out-exam", "out-dropped"]), .unplaced(["PHYS 1", "PHYS 2"])])
        XCTAssertEqual(ImportReview.classCount(review.questions), 0)
        review.addLeftOut("out-dropped")
        XCTAssertTrue(review.questions.contains(.leftOut(["out-exam"])))
        review.settle(.leftOut(["out-exam"]))
        review.settle(.unplaced(["PHYS 1"]))
        XCTAssertTrue(review.questions.contains(.unplaced(["PHYS 2"])))
        XCTAssertFalse(review.questions.contains { if case .leftOut = $0 { return true } else { return false } })
        XCTAssertEqual(review.leftOut.map(\.id), ["out-exam"], "it can still be added")
        var draft = ClassDraft(now: now, calendar: calendar)
        (draft.name, draft.weekdays) = ("PHYS 2", [3])
        review.addUnplaced("PHYS 2", as: draft, lastDay: nil)
        XCTAssertEqual(review.unplaced, ["PHYS 1"])
        XCTAssertEqual(review.items.count, 2)
    }

    func testAClassThatStartsAfterTheTermGetsAQuestion() {
        var late = bio()
        late.firstDay = day(3, 1)
        var review = review([late])
        review.setTerm(end: date(2027, 2, 1))
        XCTAssertNotNil(review.firstProblem)
        XCTAssertEqual(review.questions.first, .gap(review.items[0].id))
    }
}
