import XCTest
@testable import ClassDomain

final class FirstStepsTests: XCTestCase {
    private let today = at(2026, 9, 7)
    private let bio = PlannedClass(id: "bio:20260908", classID: "bio", classLabel: "BIO 201",
                                   scheduledStart: at(2026, 9, 8, 9), scheduledEnd: at(2026, 9, 8, 10))

    private func crew(_ id: String, _ members: Int, sent: Bool = false) -> FirstStep.Crew {
        FirstStep.Crew(id: id, memberCount: members, isInviteSent: sent)
    }

    // MARK: The timetable

    func testATimetableThatCantBeReadIsNeverEmpty() {
        let state = TimetableState.decide(canBeRead: false, lastDays: [], today: today, next: nil)
        XCTAssertEqual(state, .unknown)
        XCTAssertFalse(state.needsClasses)
    }

    func testClassesAreAskedForWithoutAnyAndAfterTheTerm() {
        XCTAssertEqual(TimetableState.decide(canBeRead: true, lastDays: [], today: today, next: nil), .none)
        XCTAssertEqual(TimetableState.decide(canBeRead: true, lastDays: [at(2026, 9, 6)], today: today, next: nil), .over)
        XCTAssertTrue(TimetableState.none.needsClasses)
        XCTAssertTrue(TimetableState.over.needsClasses)
    }

    func testATermThatStartsLaterOrEndsTodayIsATimetable() {
        // It can also have no class coming up at all, as in a holiday.
        for last in [today, at(2026, 12, 18)] {
            let state = TimetableState.decide(canBeRead: true, lastDays: [at(2026, 5, 1), last], today: today, next: nil)
            XCTAssertEqual(state, .has(next: nil))
            XCTAssertFalse(state.needsClasses)
        }
    }

    // MARK: Reading it

    private func reading(isUnlocked: Bool = true, hasDayTimes: Bool = true, live: Int = 0, deleted: Int = 0,
                         _ tracker: [TimetableReading.Meeting]?) -> TimetableReading {
        TimetableReading(isUnlocked: isUnlocked, hasDayTimes: hasDayTimes, saved: .init(live: live, deleted: deleted), tracker: tracker)
    }

    private func state(_ reading: TimetableReading, countsTests: Bool = false) -> TimetableState {
        reading.state(today: today, countsTests: countsTests, next: nil)
    }

    func testWhatCantBeReadIsMendedAndNeverAsksForClasses() {
        let bio = TimetableReading.Meeting(lastDay: at(2026, 12, 18))
        let cases: [(TimetableReading, TimetableReading.Fix)] = [
            (reading(isUnlocked: false, []), .wait),
            (reading(hasDayTimes: false, live: 1, [bio]), .openTimetable),
            (TimetableReading(isUnlocked: true, hasDayTimes: true, saved: nil, tracker: [bio]), .openTimetable),
            (TimetableReading(isUnlocked: true, hasDayTimes: true, saved: nil, tracker: nil), .openTimetable),
            (reading(live: 1, nil), .writeTracker),
            (reading(deleted: 1, nil), .writeTracker),
            (reading(live: 1, []), .writeTracker),
            (reading(live: 1, [.init(lastDay: today, isTest: true)]), .writeTracker),
            (reading(nil), .wait),
        ]
        for (reading, fix) in cases {
            XCTAssertEqual(reading.fix, fix, "\(reading)")
            XCTAssertEqual(state(reading), .unknown, "\(reading)")
        }
    }

    func testAnEmptyTimetableCanBeRead() {
        XCTAssertEqual(reading([]).fix, .none)
        XCTAssertEqual(state(reading([])), .none)
        XCTAssertEqual(state(reading(live: 1, [.init(lastDay: today)])), .has(next: nil))
    }

    func testDeletedClassesArentAnOldTerm() {
        let gone = TimetableReading.Meeting(lastDay: at(2026, 9, 6), isDeleted: true)
        XCTAssertEqual(state(reading(deleted: 1, [gone])), .none)
        XCTAssertEqual(state(reading(live: 1, deleted: 1, [gone, .init(lastDay: at(2026, 5, 1))])), .over)
        // Deleted today, after it was on: it isn't mine any more.
        XCTAssertEqual(state(reading(deleted: 1, [.init(lastDay: today, isDeleted: true)])), .none)
    }

    func testATestClassOnlyCountsWhenAskedTo() {
        let test = reading([.init(lastDay: today, isTest: true)])
        XCTAssertEqual(state(test), .none)
        XCTAssertEqual(state(test, countsTests: true), .has(next: nil))
    }

    // MARK: The step

    func testWithExamplePeopleItIsAlwaysACrew() {
        for timetable in [TimetableState.none, .over, .unknown, .has(next: bio)] {
            for classOn in [nil, "BIO 201"] {
                XCTAssertEqual(FirstStep.decide(isExample: true, timetable: timetable, classOn: classOn, crews: [crew("a", 1), crew("b", 5)]), .join)
            }
        }
    }

    /// One Crew picked: only that one is on screen.
    func testThePickedCrewsOwnStep() {
        XCTAssertEqual(FirstStep.decide(timetable: .has(next: bio), classOn: nil, crews: [crew("a", 1)]), .invite(crewID: "a"))
    }

    func testClassesThenInviteThenPhoto() {
        XCTAssertEqual(FirstStep.decide(timetable: .none, classOn: nil, crews: [crew("a", 1)]), .addClasses(newTerm: false))
        XCTAssertEqual(FirstStep.decide(timetable: .has(next: bio), classOn: nil, crews: [crew("a", 1)]), .invite(crewID: "a"))
        XCTAssertEqual(FirstStep.decide(timetable: .has(next: bio), classOn: nil, crews: [crew("a", 1, sent: true)]), .nextClass(bio))
        XCTAssertEqual(FirstStep.decide(timetable: .has(next: bio), classOn: nil, crews: [crew("a", 4)]), .nextClass(bio))
    }

    func testANewTerm() {
        XCTAssertEqual(FirstStep.decide(timetable: .over, classOn: nil, crews: [crew("a", 4)]), .addClasses(newTerm: true))
    }

    /// The Snap button is up: no second button next to it.
    func testAClassThatIsOnComesFirst() {
        XCTAssertEqual(FirstStep.decide(timetable: .has(next: nil), classOn: "BIO 201", crews: [crew("a", 1)]), .classIsOn(label: "BIO 201"))
    }

    func testWithCompanyInOneCrewNobodyIsToldToInvite() {
        XCTAssertEqual(FirstStep.decide(timetable: .has(next: bio), classOn: nil, crews: [crew("a", 1), crew("b", 2)]), .nextClass(bio))
    }

    func testAloneInSeveralTheFirstWithoutAnInvite() {
        let crews = [crew("a", 1, sent: true), crew("b", 1), crew("c", 1)]
        XCTAssertEqual(FirstStep.decide(timetable: .has(next: bio), classOn: nil, crews: crews), .invite(crewID: "b"))
    }

    func testAnUnreadableTimetableStillInvites() {
        XCTAssertEqual(FirstStep.decide(timetable: .unknown, classOn: nil, crews: [crew("a", 1)]), .invite(crewID: "a"))
        XCTAssertEqual(FirstStep.decide(timetable: .unknown, classOn: nil, crews: [crew("a", 3)]), .wait)
    }

    func testAListOfMembersThatNeverCameIsntAnEmptyCrew() {
        XCTAssertEqual(FirstStep.decide(timetable: .has(next: bio), classOn: nil, crews: [crew("a", 0)]), .nextClass(bio))
    }

    func testNothingComingUp() {
        XCTAssertEqual(FirstStep.decide(timetable: .has(next: nil), classOn: nil, crews: [crew("a", 3)]), .wait)
    }

    // MARK: A place

    func testNoPlaceWithoutACountedClassOrWithoutCompany() {
        func place(mine: Int, others: [Int]) -> Int? {
            let start = at(2026, 9, 7, 9)
            let sessions = (0..<mine).map { session(start.adding(hours: Double($0 * 2))) }
                + others.enumerated().flatMap { i, n in (0..<n).map { session(start.adding(hours: Double($0 * 2)), member: "f\(i)") } }
            let board = Scoring.weeklyLeaderboard(memberIDs: ["me"] + others.indices.map { "f\($0)" }, sessions: sessions,
                                                  weekContaining: start, calendar: newYork, at: at(2026, 9, 8))
            return Standings.standing(of: "me", in: board)?.place
        }
        XCTAssertNil(place(mine: 0, others: []))
        XCTAssertNil(place(mine: 2, others: []), "nobody to be ahead of")
        XCTAssertNil(place(mine: 0, others: [0, 0]))
        XCTAssertNil(place(mine: 0, others: [2]))
        XCTAssertEqual(place(mine: 1, others: [0]), 1)
        XCTAssertEqual(place(mine: 1, others: [1]), 1)
    }

    // MARK: What comes in later

    func testSeasonComesWithTheFirstClass() {
        func shows(_ count: Int?, season: Bool = false, results: Bool = false, change: Bool = false) -> Bool {
            Unlocks.season(classCount: count, hasSeason: season, hasResults: results, hasChange: change)
        }
        XCTAssertFalse(shows(0))
        XCTAssertTrue(shows(1))
        XCTAssertTrue(shows(nil), "can't be opened isn't none")
        XCTAssertTrue(shows(0, season: true))
        XCTAssertTrue(shows(0, results: true))
        XCTAssertTrue(shows(0, change: true), "a friend proposed one: this is where to answer")
    }

    func testTestScreensStayWhileSomethingInThemIsOn() {
        func shows(asked: Bool = false, fake: Bool = false, counts: Bool = false, saved: Bool = false) -> Bool {
            Unlocks.testScreens(isAskedFor: asked, isFakeByHand: fake, countsTestClasses: counts, hasTestClass: saved)
        }
        XCTAssertFalse(shows())
        XCTAssertTrue(shows(asked: true))
        XCTAssertTrue(shows(fake: true))
        XCTAssertTrue(shows(counts: true))
        XCTAssertTrue(shows(saved: true))
    }

    func testNumbersFromTheFirstClassThatCounts() {
        let start = at(2026, 9, 7, 9), now = at(2026, 9, 7, 12)
        func shows(_ sessions: [SessionSummary]) -> Bool { Unlocks.numbers(memberID: "me", sessions: sessions, at: now) }
        XCTAssertFalse(shows([]))
        XCTAssertFalse(shows([session(start, present: 0, status: .unverified)]), "still time to answer")
        XCTAssertFalse(shows([session(start, isTest: true)]))
        XCTAssertFalse(shows([session(start, isCancelled: true)]))
        XCTAssertFalse(shows([session(start, member: "jo")]))
        XCTAssertTrue(shows([session(start)]))
        XCTAssertTrue(shows([session(start, present: 0, status: .missed)]), "a miss counts too")
    }

    private func entry(_ sessions: [SessionSummary], badges: [Badge] = [], worn: [BadgeKind] = [], week: Int = 0, month: Int = 0,
                       at now: Date) -> Unlocks.BadgeEntry? {
        Unlocks.badges(badges, worn: worn, memberID: "me", sessions: sessions, coming: (week, month), calendar: newYork, at: now)
    }

    func testBadgesAreThereWithOneOrWhenOneIsWorn() {
        let badge = Badge(kind: .perfectWeek, classID: "", classLabel: "", earnedAt: today, periodStart: today)
        XCTAssertEqual(entry([], badges: [badge], at: today), .mine)
        XCTAssertEqual(entry([], worn: [.comeback], at: today), .mine)
    }

    func testNoBadgesOnTheFirstDay() {
        XCTAssertNil(entry([], week: 5, month: 20, at: today))
        XCTAssertNil(entry([session(at(2026, 9, 7, 9))], at: at(2026, 9, 7, 12)), "one class isn't close, also when it's the only one")
    }

    func testAPerfectWeekThatIsHalfWay() {
        let now = at(2026, 9, 9, 12)
        let went = [session(at(2026, 9, 7, 9)), session(at(2026, 9, 8, 9))]
        XCTAssertEqual(entry(went, week: 2, month: 14, at: now),
                       .close(.init(kind: .perfectWeek, progress: .classes(done: 2, of: 4))))
        XCTAssertNil(entry(went, week: 3, month: 14, at: now))
        XCTAssertNil(entry(went + [session(at(2026, 9, 9, 9), present: 0, status: .missed)], week: 1, month: 12, at: now),
                     "missed one: not this week any more")
    }

    func testNoBadgeIsCloseForAWeekWithALostClass() {
        let now = at(2026, 9, 9, 12)
        let went = [session(at(2026, 9, 7, 9)), session(at(2026, 9, 8, 9))]
        func entry(lost: SessionSummary) -> Unlocks.BadgeEntry? {
            Unlocks.badges([], worn: [], memberID: "me", sessions: went, lost: [lost], coming: (2, 14), calendar: newYork, at: now)
        }
        XCTAssertNil(entry(lost: session(at(2026, 9, 8, 14))), "this week can't be perfect any more")
        XCTAssertEqual(entry(lost: session(at(2026, 9, 4, 9))), .close(.init(kind: .perfectWeek, progress: .classes(done: 2, of: 4))),
                       "lost last week")
    }

    func testTheClosestOneIsNamed() {
        // Six photos in a row over two weeks, and a miss before them that ends the week and the month.
        let days = [8, 9, 10, 11, 14, 15].map { session(at(2026, 9, $0, 9), classID: "c\($0)", photoID: "p\($0)") }
        let missed = session(at(2026, 9, 14, 7), present: 0, status: .missed, classID: "x")
        let early = [session(at(2026, 9, 7, 9), present: 0, status: .missed)]
        XCTAssertEqual(entry(early + days, week: 9, month: 30, at: at(2026, 9, 15, 12)),
                       .close(.init(kind: .photoStreak, progress: .classes(done: 6, of: 10))))
        XCTAssertNil(entry(early + days + [missed], week: 9, month: 30, at: at(2026, 9, 15, 12)), "the row was broken")
    }
}
