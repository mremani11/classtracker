import XCTest
@testable import ClassDomain

final class ClassCalendarTests: XCTestCase {
    private let now = at(2026, 1, 15, 12)   // a Thursday
    private var week: DateInterval { Scoring.weekInterval(containing: now, calendar: newYork) }

    private func summary(_ id: String, _ start: Date, status: SessionStatus = .verified, photo: String? = nil,
                         elsewhere: Bool = false, note: String? = nil, cancelled: Bool = false, notOn: Bool = false,
                         test: Bool = false) -> SessionSummary {
        SessionSummary(id: id, memberID: "me", classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                       scheduledEnd: start.adding(minutes: 50), minutesPresent: status == .verified ? 50 : 0, status: status,
                       isTest: test, isCancelled: cancelled, photoID: photo, resolutionNote: note, classPhotoTaken: elsewhere,
                       notOnThisWeek: notOn)
    }

    private func planned(_ id: String, _ start: Date, notOn: Bool = false) -> PlannedClass {
        PlannedClass(id: id, classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                     scheduledEnd: start.adding(minutes: 50), notOnThisWeek: notOn)
    }

    func testEveryStateHasItsSquare() {
        let tuesday = at(2026, 1, 13, 9), today = at(2026, 1, 15, 9)
        XCTAssertEqual(ClassCalendar.mark(for: summary("a", tuesday, status: .missed, photo: "p"), at: now), .photo)
        XCTAssertEqual(ClassCalendar.mark(for: summary("a", tuesday), at: now), .went)
        XCTAssertEqual(ClassCalendar.mark(for: summary("a", tuesday, status: .missed, elsewhere: true), at: now), .went,
                       "a friend's photo my Crew didn't get")
        XCTAssertEqual(ClassCalendar.mark(for: summary("a", today, status: .unverified), at: now), .unsure)
        XCTAssertEqual(ClassCalendar.mark(for: summary("a", today, status: .unverified, note: "was there"), at: now), .went)
        XCTAssertEqual(ClassCalendar.mark(for: summary("a", tuesday, status: .unverified), at: now), .missed, "24 h are over")
        XCTAssertEqual(ClassCalendar.mark(for: summary("a", tuesday, status: .missed), at: now), .missed)
        XCTAssertEqual(ClassCalendar.mark(for: summary("a", tuesday, cancelled: true), at: now), .off)
        XCTAssertEqual(ClassCalendar.mark(for: summary("a", at(2026, 1, 16, 9), status: .unverified, notOn: true), at: now), .off)
        XCTAssertNil(ClassCalendar.mark(for: summary("a", tuesday, test: true), at: now))
    }

    func testResultsWinOverThePlanAndPhotosNeverDisappear() {
        let monday = at(2026, 1, 12, 9), friday = at(2026, 1, 16, 9), noon = at(2026, 1, 15, 11, 30)
        let list = ClassCalendar.classes(
            sessions: [summary("mon", monday, status: .missed)],
            planned: [planned("mon", monday), planned("thu", noon), planned("fri", friday),
                      planned("off", friday.adding(hours: 2), notOn: true)],
            photos: [CalendarPhoto(id: "live", sessionID: "thu", label: "BIO 201", takenAt: noon.adding(minutes: 5)),
                     CalendarPhoto(id: "old", sessionID: "deleted", label: "ART 1", takenAt: at(2026, 1, 13, 10)),
                     CalendarPhoto(id: "last-week", sessionID: "x", label: "ART 1", takenAt: at(2026, 1, 6, 10))],
            in: week, at: now)
        XCTAssertEqual(list.map(\.id), ["mon", "deleted", "thu", "fri", "off"])
        XCTAssertEqual(list.map(\.mark), [.missed, .photo, .photo, .upcoming, .off])
        XCTAssertEqual(list[2].photoID, "live", "the class is still on")
        let score = ClassCalendar.score(list)
        XCTAssertEqual(score.went, 1, "a photo of a class that's gone isn't counted")
        XCTAssertEqual(score.counted, 2)
        XCTAssertEqual(ClassCalendar.left(list), 1)
    }

    func testWeekShowsTheWeekendOnlyWhenThereIsClass() {
        func days(_ start: Date?) -> Int {
            let classes = ClassCalendar.classes(sessions: [], planned: start.map { [planned("x", $0)] } ?? [], in: week, at: now)
            return ClassCalendar.weekDays(of: week, classes: classes, calendar: newYork).count
        }
        XCTAssertEqual(days(nil), 5)
        XCTAssertEqual(days(at(2026, 1, 16, 9)), 5)
        XCTAssertEqual(days(at(2026, 1, 17, 9)), 6)
        XCTAssertEqual(days(at(2026, 1, 18, 9)), 7)
    }

    func testMonthRules() throws {
        let month = Scoring.monthInterval(containing: now, calendar: newYork)
        let sessions = [
            summary("1", at(2026, 1, 5, 9), photo: "p"), summary("2", at(2026, 1, 5, 11), status: .missed),
            summary("3", at(2026, 1, 6, 9)), summary("4", at(2026, 1, 6, 11), status: .missed),
            summary("5", at(2026, 1, 7, 9), status: .missed), summary("6", at(2026, 1, 7, 11), status: .missed),
            summary("7", at(2026, 1, 8, 9), cancelled: true),
        ]
        let classes = ClassCalendar.classes(sessions: sessions, planned: [planned("8", at(2026, 1, 16, 9))], in: month, at: now)
        let grid = ClassCalendar.monthGrid(month, classes: classes, calendar: newYork)
        XCTAssertEqual(grid.count, 5, "1 January 2026 is a Thursday")
        XCTAssertTrue(grid.allSatisfy { $0.count == 5 })
        XCTAssertNil(grid[0][2])
        XCTAssertEqual(newYork.component(.day, from: try XCTUnwrap(grid[0][3]).date), 1)
        let second = grid[1].compactMap { $0 }
        XCTAssertEqual(second.map(\.mark), [.photo, .went, .missed, .off, nil])
        XCTAssertEqual(second.map(\.missed), [1, 1, 0, 0, 0], "a photo day keeps its photo and gets a small ✕")
        XCTAssertEqual(second[0].photoID, "p")
        XCTAssertEqual(grid[2][4]?.mark, .upcoming)
    }

    func testShortLabels() {
        XCTAssertEqual(ClassLabel.short("BIO 201"), "BIO")
        XCTAssertEqual(ClassLabel.short("STAT200"), "STAT")
        XCTAssertEqual(ClassLabel.short("CS-61A"), "CS")
        XCTAssertEqual(ClassLabel.short("Calculus II"), "Calculus II")
        XCTAssertEqual(ClassLabel.short("ART"), "ART")
        XCTAssertEqual(ClassLabel.short("Econ 101"), "Econ 101")
    }

    /// The card on Me opens under the row its class is in.
    func testTheRowOfAClassInItsDay() {
        let monday = at(2026, 1, 12, 9), tuesday = at(2026, 1, 13, 9)
        let list = ClassCalendar.classes(sessions: [], planned: [planned("m2", monday.adding(hours: 2)), planned("m1", monday),
                                                                 planned("t1", tuesday), planned("m3", monday.adding(hours: 5))],
                                         in: week, at: now)
        XCTAssertEqual(["m1", "m2", "m3", "t1"].map { ClassCalendar.row(of: $0, in: list, calendar: newYork) }, [0, 1, 2, 0])
        XCTAssertNil(ClassCalendar.row(of: "gone", in: list, calendar: newYork))
    }
}
