import XCTest
import ClassDomain
@testable import ClassSync

/// The made-up semester gives the yearbook the drawings show, through the real rules.
final class YearbookSeedTests: XCTestCase {
    func testTheMadeUpSemesterLooksLikeTheDrawing() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
        let crew = SeedData.crews(now: now, calendar: calendar)[1]
        let semester = SeedData.finishedSemester(now: now, calendar: calendar)
        XCTAssertTrue(semester.isOver(at: now))
        let sessions = SeedData.finishedSemesterSessions(memberIDs: crew.group.memberIDs, me: SeedData.meID, now: now, calendar: calendar)
        let book = try XCTUnwrap(Yearbooks.make(semester, crewID: crew.group.id, crewName: crew.group.name, members: crew.members,
                                                me: SeedData.meID, sessions: sessions, calendar: calendar, at: now))
        XCTAssertEqual(book.term, .fall)
        XCTAssertEqual(book.people.count, 6)
        let mine = try XCTUnwrap(book.mine)
        XCTAssertEqual(mine.attended, 118)
        XCTAssertEqual(mine.missed, 10)
        XCTAssertEqual(mine.weeksInARow, 6)
        XCTAssertEqual(mine.sameTime, ["Jo"])
        let awards = Dictionary(uniqueKeysWithValues: book.people.map { ($0.name, $0.award?.kind) })
        XCTAssertEqual(awards["Jo"], .mostLikelyToBeEarly)
        XCTAssertEqual(awards["Alex"], .bestComeback)
        XCTAssertEqual(awards["Priya"], .fiveMoreMinutes)
        XCTAssertEqual(awards["Oscar"], .neverMissedAFriday)
        XCTAssertEqual(awards["Dev"], .mysteriousAbsence)
        XCTAssertEqual(Set(book.people.compactMap { $0.award?.kind }).count, 6, "six different ones")
    }
}
