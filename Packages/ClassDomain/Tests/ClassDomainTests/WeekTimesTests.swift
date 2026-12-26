import XCTest
@testable import ClassDomain

/// A class with another time on some of its days: 8:30 on Tuesdays, 9:30 on Fridays.
final class WeekTimesTests: XCTestCase {
    private let tue = 3, thu = 5, fri = 6
    /// Tuesdays 8:30 to 9:20, Fridays 9:30 to 10:20.
    private var bio: WeekTimes { WeekTimes(startMinute: 510, endMinute: 560, days: [6: DayTime(startMinute: 570, endMinute: 620)]) }

    func testEachDayHasItsTime() {
        XCTAssertEqual([bio.start(on: tue), bio.end(on: tue), bio.start(on: fri), bio.end(on: fri)], [510, 560, 570, 620])
        XCTAssertEqual(bio.start(on: nil), 510)
        XCTAssertEqual(bio.slots(for: [thu, fri, tue]).map(\.weekdays), [[tue, thu], [fri]])
        XCTAssertEqual(WeekTimes(startMinute: 540, endMinute: 590).slots(for: [2, 4, 1]).map(\.weekdays), [[2, 4, 1]], "Monday first")
    }

    func testAnotherStartKeepsTheLength() {
        var times = WeekTimes(startMinute: 510, endMinute: 560)
        times.setStart(570, on: fri)
        XCTAssertEqual(times, bio)
        times.setEnd(645, on: fri)
        XCTAssertEqual([times.start(on: fri), times.end(on: fri), times.end(on: tue)], [570, 645, 560])
        times.setStart(1430, on: fri)
        XCTAssertEqual(times.end(on: fri), 1439, "not past midnight")
        // Only the end: the start is the one it had.
        var end = WeekTimes(startMinute: 510, endMinute: 560)
        end.setEnd(600, on: fri)
        end.startMinute = 500
        XCTAssertEqual(end.start(on: fri), 510)
    }

    func testADayThatIsNotDifferentAnyMoreIsAnOrdinaryDay() {
        var times = bio
        times.setStart(510, on: fri)
        XCTAssertEqual(times.tidied(for: [tue, fri]), WeekTimes(startMinute: 510, endMinute: 560))
        XCTAssertEqual(WeekTimes(startMinute: 510, endMinute: 560, days: [6: DayTime(room: " ")]).tidied(for: [tue, fri]).days, [:])
        XCTAssertEqual(WeekTimes(startMinute: 510, endMinute: 560, days: [6: DayTime(room: "LAB 2")]).tidied(for: [tue, fri]).days, [6: DayTime(room: "LAB 2")])
    }

    func testADayThatGoesTakesItsTimeWithIt() {
        XCTAssertEqual(bio.kept(for: [tue]), WeekTimes(startMinute: 510, endMinute: 560))
        XCTAssertEqual(bio.kept(for: [fri]), WeekTimes(startMinute: 570, endMinute: 620), "nobody is left at the shared time")
        XCTAssertEqual(bio.kept(for: [tue, fri]), bio)
        XCTAssertEqual(bio.kept(for: []).days, [:])
    }

    func testTheSameTimesWrittenDifferently() {
        let other = WeekTimes(startMinute: 570, endMinute: 620, days: [3: DayTime(startMinute: 510, endMinute: 560, room: "A 1")])
        XCTAssertTrue(bio.isSame(as: other, on: [tue, fri]))
        XCTAssertFalse(bio.isSame(as: other, on: [tue, thu]))
    }

    func testMissingEnds() {
        var times = WeekTimes(startMinute: 510, endMinute: 560, days: [6: DayTime(startMinute: 570)])
        XCTAssertNil(times.end(on: fri), "not Tuesday's end")
        XCTAssertTrue(times.missesEnd(for: [tue, fri]))
        XCTAssertFalse(times.missesEnd(for: [tue]))
        times.fillEnds(length: 75)
        XCTAssertEqual([times.end(on: tue), times.end(on: fri)], [560, 645])
    }

    func testItIsSavedAndReadBack() throws {
        let days = bio.days
        XCTAssertEqual(try JSONDecoder().decode([Int: DayTime].self, from: JSONEncoder().encode(days)), days)
    }

    // MARK: Imports

    private func found(_ days: Set<Int>, _ start: Int, _ end: Int?, _ rhythm: MeetingRecurrence? = .weekly, room: String? = nil,
                       name: String = "BIO 201") -> ImportedClass {
        ImportedClass(name: name, weekdays: days, startMinute: start, endMinute: end, room: room, recurrence: rhythm)
    }

    private func join(_ classes: [ImportedClass], _ existing: [ExistingClass] = []) -> [ImportedClass] {
        TimetableImport.joinedByDay(TimetableImport.ordered(classes), existing: existing, calendar: newYork)
    }

    private func jan(_ day: Int) -> CalendarDay { CalendarDay(year: 2027, month: 1, day: day) }

    func testOneClassWithTwoTimesIsJoined() {
        let joined = join([found([tue], 510, 560, room: "SCI 1"), found([fri], 570, 620, room: "LAB 2"), found([thu], 510, 560, name: "CHEM 110")])
        XCTAssertEqual(joined.map(\.name), ["BIO 201", "CHEM 110"])
        XCTAssertEqual(joined[0].weekdays, [tue, fri])
        XCTAssertTrue(joined[0].times.isSame(as: bio, on: [tue, fri]))
        XCTAssertEqual(joined[0].room, "SCI 1")
        XCTAssertEqual(joined[0].dayTimes[fri]?.room, "LAB 2")
        // The time of most days is the shared one.
        let most = join([found([2], 600, 650), found([3, 5, 6], 540, 590)])
        XCTAssertEqual(most.map(\.startMinute), [540])
        XCTAssertEqual(most[0].dayTimes, [2: DayTime(startMinute: 600, endMinute: 650)])
    }

    func testWhatIsNotClearlyOneClassStaysApart() {
        XCTAssertEqual(join([found([2], 540, 590), found([2], 840, 890), found([fri], 600, 650)]).count, 3, "twice on Mondays")
        XCTAssertEqual(join([found([tue], 510, 560), found([fri], 570, 620, .everyTwoWeeks(anchor: jan(8)))]).count, 2, "another rhythm")
        XCTAssertEqual(join([found([tue], 510, 560, nil), found([fri], 570, 620, nil)]).count, 2, "a rhythm that is asked for each")
        XCTAssertEqual(join([found([tue], 510, 560, name: ""), found([fri], 570, 620, name: "")]).count, 2, "no name")
        // One stops before the other starts.
        var early = found([tue], 510, 560), late = found([fri], 570, 620)
        (early.firstDay, early.lastDay, late.firstDay) = (jan(5), jan(12), jan(15))
        XCTAssertEqual(join([early, late]).count, 2)
    }

    func testEveryTwoWeeksIsJoinedInTheSameWeeksOnly() {
        func two(_ day: Int, _ first: Int, _ start: Int) -> ImportedClass {
            var c = found([day], start, start + 50, .everyTwoWeeks(anchor: jan(first)))
            c.firstDay = jan(first)
            return c
        }
        XCTAssertEqual(join([two(tue, 5, 510), two(fri, 8, 570)]).count, 1)
        XCTAssertEqual(join([two(tue, 5, 510), two(fri, 15, 570)]).count, 2)
    }

    func testTwoSavedClassesStayTwo() {
        func saved(_ id: String, _ day: Int, _ start: Int) -> ExistingClass {
            ExistingClass(id: id, name: "Bio 201", weekdays: [day], startMinute: start, endMinute: start + 50, firstDay: jan(4),
                          lastDay: CalendarDay(year: 2027, month: 4, day: 9))
        }
        let parts = [found([tue], 510, 560), found([fri], 570, 620)]
        XCTAssertEqual(join(parts, [saved("a", tue, 510), saved("b", fri, 570)]).count, 2)
        XCTAssertEqual(join(parts, [saved("a", tue, 510)]).count, 1)
    }

    func testTheDaysOfOneSavedClassAreJoinedBesideAnother() {
        func saved(_ id: String, _ days: Set<Int>) -> ExistingClass {
            ExistingClass(id: id, name: "BIO 201", weekdays: days, startMinute: 510, endMinute: 560, firstDay: jan(4), lastDay: jan(29))
        }
        let all = [found([tue], 510, 560), found([fri], 570, 620), found([2], 840, 890)]
        let joined = join(all, [saved("lecture", [tue, fri]), saved("lab", [2])])
        XCTAssertEqual(Set(joined.map(\.weekdays)), [[tue, fri], [2]])
        XCTAssertEqual(Set(joined.map(\.id)).count, 2)
        XCTAssertEqual(join(all, [saved("lecture", [tue, fri])]).count, 1)
    }

    func testMatchAndClashLookAtEachDay() throws {
        let joined = try XCTUnwrap(join([found([tue], 510, 560), found([fri], 570, 620)]).first)
        var saved = ExistingClass(id: "bio", name: "Bio 201", weekdays: [tue, fri], startMinute: 510, endMinute: 560, dayTimes: bio.days,
                                  firstDay: jan(4), lastDay: CalendarDay(year: 2027, month: 4, day: 9))
        XCTAssertEqual(TimetableImport.match(joined, against: [saved], calendar: newYork), .duplicate(existingID: "bio"))
        // On Fridays at 8:30 there is nothing, on Fridays at 9:45 there is.
        XCTAssertEqual(TimetableImport.clashes(found([fri], 510, 560, name: "CHEM 110"), with: [saved], calendar: newYork), [])
        XCTAssertEqual(TimetableImport.clashes(found([fri], 585, 600, name: "CHEM 110"), with: [saved], calendar: newYork).map(\.id), ["bio"])
        saved.dayTimes = [:]
        XCTAssertEqual(TimetableImport.match(joined, against: [saved], calendar: newYork), .differs(existingID: "bio"))
    }

    // MARK: Whose calendars

    func testGoogleAndOutlookAreOnlyNamedWhenItIsClear() {
        func provider(_ kind: CalendarProvider.AccountKind, _ account: String, _ calendars: [String] = ["Home"]) -> CalendarProvider {
            CalendarProvider(kind: kind, account: account, calendars: calendars)
        }
        XCTAssertEqual(provider(.calDAV, "Gmail"), .google)
        XCTAssertEqual(provider(.calDAV, "Google"), .google)
        XCTAssertEqual(provider(.calDAV, "School", ["ana@gmail.com", "Holidays"]), .google, "renamed")
        XCTAssertEqual(provider(.calDAV, "iCloud"), .other)
        XCTAssertEqual(provider(.calDAV, "iCloud", ["ana@gmail.com"]), .other)
        XCTAssertEqual(provider(.other, "Default"), .other, "on this iPhone only")
        XCTAssertEqual(provider(.calDAV, "Fastmail"), .other)
        XCTAssertEqual(provider(.exchange, "School"), .outlook)
        XCTAssertEqual(provider(.exchange, "Outlook"), .outlook)
    }
}
