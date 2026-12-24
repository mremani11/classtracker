import XCTest
@testable import ClassDomain

final class SemesterTests: XCTestCase {
    private func term(_ from: Date, _ to: Date) -> DateInterval { DateInterval(start: from, end: to) }

    private func find(seasons: [Season] = [], terms: [DateInterval] = [], sessions: [SessionSummary] = [],
                      now: Date = later) -> [Semester] {
        Semesters.find(seasons: seasons, terms: terms, sessions: sessions, calendar: newYork, at: now)
    }

    func testATermIsOverADayAfterItsLastDay() throws {
        let fall = try XCTUnwrap(find(terms: [term(at(2026, 9, 8), at(2026, 12, 19))]).first)
        XCTAssertEqual(fall.id, "2026-09-07", "its first Monday")
        XCTAssertFalse(fall.isOver(at: at(2026, 12, 19, 23)), "Friday's class can still be answered for")
        XCTAssertTrue(fall.isOver(at: at(2026, 12, 20)))
    }

    func testBlocksAreOneSemesterAndTheNextTermIsAnother() {
        let found = find(terms: [
            term(at(2027, 1, 4), at(2027, 4, 17)),    // after a short break of two weeks
            term(at(2026, 9, 8), at(2026, 10, 24)),   // first block
            term(at(2026, 11, 2), at(2026, 12, 21)),  // second block, a week later
            term(at(2026, 9, 8), at(2026, 12, 12)),
        ])
        XCTAssertEqual(found.map(\.start), [at(2026, 9, 8), at(2027, 1, 4)])
        XCTAssertEqual(found.map(\.end), [at(2026, 12, 21), at(2027, 4, 17)])
        // Ten days apart, but together longer than half a year: not one semester.
        XCTAssertEqual(find(terms: [term(at(2027, 1, 11), at(2027, 5, 1)), term(at(2027, 5, 10), at(2027, 8, 20))]).count, 2)
    }

    func testTheCrewsSeasonWinsOverMyTimetable() {
        let season = Season(id: "s", name: "First semester", start: at(2026, 9, 1), end: at(2026, 12, 12))
        let older = Season(id: "s", name: "First semester", start: at(2026, 9, 1), end: at(2026, 12, 24))
        let stray = [session(at(2026, 12, 15, 10))]
        let found = find(seasons: [season, older], terms: [term(at(2026, 9, 8), at(2026, 12, 19))], sessions: stray)
        XCTAssertEqual(found.map(\.end), [season.end], "one semester; the last days alone aren't another")
    }

    func testWithoutDatesItEndsAfterABreak() throws {
        // Every Monday from 7 September to 7 December, except one week off.
        let mondays = [0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13].map { at(2026, 9, 7, 10).addingTimeInterval(Double($0) * 7 * 86_400) }
        let fall = try XCTUnwrap(find(sessions: mondays.map { session($0) }, now: at(2027, 1, 20)).first)
        XCTAssertEqual(fall.start, at(2026, 9, 7))
        XCTAssertEqual(fall.end, at(2026, 12, 14))
        XCTAssertFalse(fall.isOver(at: at(2027, 1, 3)))
        XCTAssertTrue(fall.isOver(at: at(2027, 1, 4)), "three weeks without a class")
        let both = find(sessions: (mondays + [at(2027, 1, 4, 10)]).map { session($0) })
        XCTAssertEqual(both.map(\.start), [at(2026, 9, 7), at(2027, 1, 4)])
        XCTAssertEqual(find(sessions: [session(at(2026, 9, 7, 10), isTest: true)]), [], "a test class isn't school")
    }
}

final class YearbookTests: XCTestCase {
    private let fall = Semester(id: "2026-09-07", start: at(2026, 9, 7), end: at(2026, 12, 19), readyAt: at(2026, 12, 20))
    private let jo = Member(id: "jo", displayName: "Jo"), maya = Member(id: "me", displayName: "Maya"), sam = Member(id: "sam", displayName: "Sam")

    /// Class number `n` of the weekday (0 is Monday) at `hour`, one a week.
    private func classes(_ who: String, day: Int = 0, hour: Int = 10, weeks: Range<Int> = 0..<14, missed: Set<Int> = [],
                         photos: Bool = false) -> [SessionSummary] {
        weeks.map { week in
            let start = newYork.date(byAdding: .day, value: 7 * week + day, to: at(2026, 9, 7, hour))!
            return session(start, present: missed.contains(week) ? 0 : 50, status: missed.contains(week) ? .missed : .verified,
                           member: who, classID: "c\(day)-\(hour)", photoID: photos && !missed.contains(week) ? "\(who)-\(week)" : nil)
        }
    }

    private func make(_ members: [Member], _ sessions: [SessionSummary], me: String? = "me", now: Date = at(2026, 12, 20)) -> Yearbook? {
        Yearbooks.make(fall, crewID: "lab", crewName: "Lab Rats", members: members, me: me, sessions: sessions, calendar: newYork, at: now)
    }

    private func award(_ book: Yearbook?, _ id: String) -> YearbookAward.Kind? { book?.people.first { $0.memberID == id }?.award?.kind }

    func testNumbersComeFromTheSemesterOnly() throws {
        let mine = classes("me", missed: [2, 3]) + classes("me", day: 2, missed: [9])
        let other = [session(at(2026, 8, 31, 10), member: "me"), session(at(2027, 1, 4, 10), member: "me"),
                     session(at(2026, 9, 8, 10), member: "me", isCancelled: true), session(at(2026, 9, 8, 12), member: "me", isTest: true)]
        let book = try XCTUnwrap(make([maya, jo], mine + other + classes("jo")))
        let page = try XCTUnwrap(book.mine)
        XCTAssertEqual(page.attended, 25)
        XCTAssertEqual(page.missed, 3)
        XCTAssertEqual(page.weeksInARow, 5, "weeks 5 to 9")
        XCTAssertEqual(page.sameTime, ["Jo"])
        XCTAssertNil(page.countsFrom)
        XCTAssertEqual(page.classes.map(\.start), page.classes.map(\.start).sorted())
        XCTAssertEqual(book.me?.counted, 28)
        XCTAssertEqual(book.term, .fall)
        XCTAssertEqual(book.year, 2026)
        XCTAssertEqual(book.people.map(\.name), ["Jo", "Maya"], "best attendance first")
    }

    func testAwards() {
        // Jo is up early; I'm back after every miss; Sam sleeps in and has missed the most.
        let sessions = classes("jo", hour: 8, missed: [1]) + classes("jo", day: 4, missed: [5])
            + classes("me", missed: [1, 3, 5, 7]) + classes("me", day: 4, missed: [2])
            + classes("sam", hour: 8, missed: [2, 3, 4, 5, 6, 7, 8, 9]) + classes("sam", day: 4, missed: [3])
        let book = make([maya, jo, sam], sessions)
        XCTAssertEqual(award(book, "jo"), .mostLikelyToBeEarly)
        XCTAssertEqual(award(book, "me"), .bestComeback)
        XCTAssertEqual(award(book, "sam"), .fiveMoreMinutes)
        // Never missed a Friday comes before a teasing one.
        let friday = make([maya, jo, sam], sessions.filter { !($0.memberID == "sam" && $0.classID == "c4-10") } + classes("sam", day: 4))
        XCTAssertEqual(award(friday, "sam"), .neverMissedAFriday)
    }

    func testTiesShareAPrizeAndNobodyIsTeasedForOne() {
        let quiet = Member(id: "ria", displayName: "Ria")
        // Jo and Sam did exactly the same. Ria and I both missed 6, the most.
        let sessions = classes("jo", missed: []) + classes("jo", day: 1, missed: [1], photos: true)
            + classes("sam", missed: []) + classes("sam", day: 1, missed: [1], photos: true)
            + classes("me", weeks: 0..<13, missed: [0, 1, 2, 3, 4, 5]) + classes("ria", weeks: 0..<13, missed: [0, 1, 2, 3, 4, 5])
        let book = make([maya, jo, sam, quiet], sessions)
        XCTAssertEqual(award(book, "jo"), award(book, "sam"))
        XCTAssertEqual(book?.people.first { $0.memberID == "jo" }?.award, YearbookAward(kind: .wonTheMostWeeks, count: 14))
        XCTAssertNotEqual(award(book, "me"), .mysteriousAbsence)
        XCTAssertNotEqual(award(book, "ria"), .mysteriousAbsence)
    }

    func testACrewOfTwoWhoDidTheSame() throws {
        let book = try XCTUnwrap(make([maya, jo], classes("me") + classes("jo")))
        XCTAssertEqual(award(book, "me"), .neverMissedAClass)
        XCTAssertEqual(award(book, "jo"), .neverMissedAClass)
        XCTAssertEqual(book.mine?.sameTime, ["Jo"])
        // The same misses too: nothing sets them apart, so there's no "most" of anything.
        let tied = make([maya, jo], classes("me", missed: [3, 9]) + classes("jo", missed: [3, 9]))
        XCTAssertNil(award(tied, "me"))
        XCTAssertNil(award(tied, "jo"))
    }

    func testAloneInTheCrew() throws {
        let book = try XCTUnwrap(make([maya], classes("me", missed: [3, 9], photos: true)))
        XCTAssertNil(award(book, "me"), "the most of one person is nothing")
        XCTAssertEqual(book.mine?.sameTime, [])
    }

    func testWhoIsInIt() throws {
        var late = sam, next = Member(id: "new", displayName: "New")
        late.joinedAt = at(2026, 11, 1)
        next.joinedAt = at(2027, 1, 10)
        let idle = Member(id: "idle", displayName: "Idle")
        let sessions = classes("me") + classes("sam", weeks: 9..<14) + classes("new")
        let book = try XCTUnwrap(make([maya, late, next, idle], sessions, now: at(2027, 1, 12)))
        XCTAssertEqual(Set(book.people.map(\.memberID)), ["me", "sam"], "not who joined after it, not who had no class")
        XCTAssertNil(make([idle], []), "nobody had a class: no book")
        XCTAssertNil(make([maya, jo], classes("jo"))?.mine, "a book without my pages")
    }

    func testAPartlyRecordedSemesterSaysSo() throws {
        let book = try XCTUnwrap(make([maya, jo], classes("me", weeks: 5..<14) + classes("jo")))
        XCTAssertEqual(book.mine?.countsFrom, at(2026, 10, 12, 10))
    }

    func testSameTimeCountsOverlaps() {
        // Sam's class starts half an hour into mine; Jo is there only on 3 days.
        let half = (0..<10).map { session(newYork.date(byAdding: .day, value: 7 * $0, to: at(2026, 9, 7, 10, 30))!, member: "sam") }
        let sessions = classes("me") + half + classes("jo", weeks: 0..<3)
        XCTAssertEqual(make([maya, jo, sam], sessions)?.mine?.sameTime, ["Sam"])
        XCTAssertEqual(make([maya, jo], classes("me") + classes("jo", hour: 11))?.mine?.sameTime, [], "never at the same time")
        XCTAssertEqual(make([maya, jo, sam], classes("me") + classes("jo") + classes("sam"))?.mine?.sameTime, [], "both just as often")
    }

    func testNames() {
        func name(_ from: Date, _ to: Date) -> String {
            let n = Yearbooks.name(Semester(id: "", start: from, end: to, readyAt: to), calendar: newYork)
            return "\(n.term?.rawValue ?? "year") \(n.year)"
        }
        XCTAssertEqual(name(at(2026, 8, 24), at(2026, 12, 12)), "fall 2026")
        XCTAssertEqual(name(at(2027, 1, 4), at(2027, 4, 30)), "spring 2027")
        XCTAssertEqual(name(at(2027, 5, 10), at(2027, 8, 14)), "summer 2027")
        XCTAssertEqual(name(at(2026, 9, 1), at(2027, 6, 1)), "year 2027")
    }

    // MARK: Keeping them

    func testAPrintedBookStays() throws {
        let first = try XCTUnwrap(make([maya, jo], classes("me") + classes("jo", missed: [1])))
        XCTAssertFalse(Yearbooks.isDue(fall, saved: nil, at: at(2026, 12, 19)))
        XCTAssertTrue(Yearbooks.isDue(fall, saved: nil, at: at(2027, 3, 1)))
        XCTAssertTrue(Yearbooks.isDue(fall, saved: first, at: at(2026, 12, 26)))
        XCTAssertFalse(Yearbooks.isDue(fall, saved: first, at: at(2026, 12, 27)))

        // A late change is taken over, and the book is as old as it was.
        let changed = try XCTUnwrap(make([maya, jo], classes("me") + classes("jo", missed: [1, 2]), now: at(2026, 12, 22)))
        let kept = Yearbooks.keep(first, or: changed)
        XCTAssertEqual(kept.people, changed.people)
        XCTAssertEqual(kept.madeAt, first.madeAt)
        // Jo left: the book still has Jo.
        let without = try XCTUnwrap(make([maya], classes("me"), now: at(2026, 12, 22)))
        XCTAssertEqual(Yearbooks.keep(first, or: without), first)
        // Unless the semester turned out to be longer.
        var longer = without
        longer.end = at(2027, 1, 9)
        XCTAssertEqual(Yearbooks.keep(first, or: longer), longer)
        XCTAssertTrue(Yearbooks.isDue(Semester(id: fall.id, start: fall.start, end: longer.end, readyAt: longer.end), saved: first, at: at(2027, 3, 1)))
    }

    func testTheShelf() throws {
        let book = try XCTUnwrap(make([maya, jo], classes("me") + classes("jo")))
        var other = book, moved = book, spring = book
        other.crewID = "roomies"
        other.crewName = "Roomies"
        moved.semesterID = "2026-08-31"
        moved.start = at(2026, 9, 1)
        moved.madeAt = at(2026, 12, 24)
        spring.semesterID = "2027-01-04"
        spring.start = at(2027, 1, 4)
        spring.end = at(2027, 4, 30)
        XCTAssertEqual(Yearbooks.shelf([book, other, spring, moved]).map(\.id), [spring.id, other.id, moved.id])
    }

    func testABookSurvivesNewerAwards() throws {
        let book = try XCTUnwrap(make([maya, jo], classes("me") + classes("jo")))
        let json = String(decoding: try JSONEncoder().encode(book), as: UTF8.self)
        XCTAssertEqual(try JSONDecoder().decode(Yearbook.self, from: Data(json.utf8)), book)
        let newer = json.replacingOccurrences(of: "neverMissedAClass", with: "loudestSnacks")
        let read = try JSONDecoder().decode(Yearbook.self, from: Data(newer.utf8))
        XCTAssertEqual(read.people.map(\.name), book.people.map(\.name))
        XCTAssertNil(read.people[0].award)
    }
}
