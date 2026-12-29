import XCTest
@testable import ClassDomain

/// Classes known only by their number per day (D41), phones that stay silent (D42).
final class DueClassesTests: XCTestCase {
    /// Mon 11 Jan 2027.
    private let monday = CalendarDay(year: 2027, month: 1, day: 11)

    private func due(_ days: [Int], from: CalendarDay? = nil, zone: String = "America/New_York",
                     absences: [DueClasses.Absence] = []) -> DueClasses {
        DueClasses(from: from ?? monday, zone: zone, days: days, absences: absences)
    }

    private func result(_ day: CalendarDay, _ classID: String = "bio", hour: Int = 10, status: SessionStatus = .verified,
                        isTest: Bool = false, notOn: Bool = false, calendar: Calendar = newYork) -> SessionSummary {
        let start = day.date(in: calendar)!.adding(hours: Double(hour))
        return SessionSummary(id: "\(classID):\(day.compact)", memberID: "sam", classID: classID, classLabel: "Bio", scheduledStart: start,
                              scheduledEnd: start.adding(minutes: 50), minutesPresent: status == .verified ? 50 : 0, status: status,
                              isTest: isTest, notOnThisWeek: notOn)
    }

    private func unreported(_ due: DueClasses, _ summaries: [SessionSummary] = [], cancellations: [Cancellation] = [],
                            joinedAt: Date? = nil, since: Date? = nil) -> [SessionSummary] {
        due.unreported(by: "sam", summaries: summaries, cancellations: cancellations, memberIDs: ["sam", "jo", "ria"],
                       joinedAt: joinedAt, since: since)
    }

    // MARK: Days

    func testDaysAsText() {
        XCTAssertEqual(monday.compact, "20270111")
        XCTAssertEqual(CalendarDay(compact: "20270111"), monday)
        for bad in ["2027011", "202701111", "2027011x", "20271311", "20270100", "+2027011", ""] {
            XCTAssertNil(CalendarDay(compact: bad), bad)
        }
        XCTAssertEqual(CalendarDay(ofClassID: "bio#r0#d3:20270111"), monday)
        XCTAssertNil(CalendarDay(ofClassID: "bio"))
        XCTAssertEqual(CalendarDay(year: 2026, month: 12, day: 28).adding(days: 35), CalendarDay(year: 2027, month: 2, day: 1))
        XCTAssertEqual(CalendarDay(year: 2027, month: 3, day: 13).adding(days: 2), CalendarDay(year: 2027, month: 3, day: 15), "clocks change")
    }

    func testOnlyADigitPerDayAndThirtyFiveDays() {
        let d = due([12, -1] + Array(repeating: 1, count: 60))
        XCTAssertEqual(d.days.count, 35)
        XCTAssertEqual(d.days.prefix(3), [9, 0, 1])
    }

    // MARK: When it counts

    func testPendingFromTheMiddleOfItsDayAndMissedADayAfterIt() throws {
        let s = try XCTUnwrap(unreported(due([1])).first)
        XCTAssertTrue(s.isUnreported)
        XCTAssertEqual(s.scheduledEnd, at(2027, 1, 12))
        XCTAssertEqual(s.scoringState(at: at(2027, 1, 11, 11, 59)), .test, "it says nothing yet")
        XCTAssertFalse(s.isPending(at: at(2027, 1, 11, 11, 59)))
        XCTAssertEqual(s.scoringState(at: at(2027, 1, 11, 12)), .pending)
        XCTAssertEqual(s.scoringState(at: at(2027, 1, 12)), .pending)
        XCTAssertEqual(s.scoringState(at: at(2027, 1, 12, 23, 59)), .pending)
        XCTAssertEqual(s.scoringState(at: at(2027, 1, 13)), .counted(attended: false))
        XCTAssertFalse(Badges.isEarlyClass(s, calendar: makeCalendar("Asia/Tokyo")))
    }

    func testTheMembersOwnZoneSaysWhenTheDayIsOver() throws {
        let s = try XCTUnwrap(unreported(due([1], zone: "Europe/Amsterdam")).first)
        XCTAssertEqual(s.scheduledEnd, at(2027, 1, 12, 0, 0, amsterdam))
        XCTAssertEqual(s.scheduledStart, at(2027, 1, 11, 12, 0, amsterdam))
        XCTAssertTrue(unreported(due([1], zone: "nowhere")).isEmpty, "a zone this phone doesn't know")
    }

    func testAClassInAWeekThatIsOverIsNeverNothing() throws {
        // Sunday 17 January, somewhere west of whoever looks. Their week is over: the class is pending, or it's in the next week.
        let sunday = CalendarDay(year: 2027, month: 1, day: 17)
        for (theirs, mine) in [("America/Los_Angeles", amsterdam), ("Pacific/Honolulu", makeCalendar("Pacific/Auckland")), ("America/New_York", newYork)] {
            let s = try XCTUnwrap(unreported(due([1], from: sunday, zone: theirs)).first)
            let week = Scoring.weekInterval(containing: at(2027, 1, 13, 12, 0, mine), calendar: mine)
            let line = Scoring.score(for: "sam", sessions: [s], in: week, at: week.end)
            XCTAssertEqual(line.pendingCount, s.scheduledStart < week.end ? 1 : 0, theirs)
            XCTAssertEqual(line.countedCount, 0, theirs)
        }
        // The board made before that is made again.
        let s = try XCTUnwrap(unreported(due([1])).first)
        XCTAssertEqual(Standings.goodUntil([s], at: at(2027, 1, 11, 9), calendar: newYork), at(2027, 1, 11, 12))
        XCTAssertEqual(Standings.goodUntil([s], at: at(2027, 1, 11, 13), calendar: newYork), at(2027, 1, 13))
    }

    func testTheDayTheClocksChange() throws {
        // Sun 14 Mar 2027 has 23 hours in New York.
        let day = CalendarDay(year: 2027, month: 3, day: 14)
        let s = try XCTUnwrap(unreported(due([1], from: day)).first)
        XCTAssertEqual(s.scheduledEnd, at(2027, 3, 15))
        XCTAssertEqual(s.scheduledStart, at(2027, 3, 14, 12))
    }

    // MARK: What lowers the number

    func testAResultTakesTheirPlaceOneForOne() {
        let d = due([3, 1])
        XCTAssertEqual(unreported(d).count, 4)
        XCTAssertEqual(unreported(d, [result(monday)]).count, 3)
        XCTAssertEqual(unreported(d, [result(monday), result(monday, "chem", status: .missed), result(monday, "art", status: .unverified)]).count, 1)
        XCTAssertEqual(unreported(due([1]), [result(monday), result(monday, "chem")]).count, 0, "more than announced")
        var other = result(monday)
        other.memberID = "jo"
        XCTAssertEqual(unreported(d, [other]).count, 4, "somebody else's")
        XCTAssertEqual(unreported(d, unreported(d)).count, 4, "worked out again from its own result")
        XCTAssertEqual(Set(unreported(d).map(\.id)).count, 4)
    }

    func testClassesOutsideTheNumberDontLowerIt() {
        XCTAssertEqual(unreported(due([1]), [result(monday, isTest: true)]).count, 1)
        XCTAssertEqual(unreported(due([1]), [result(monday, notOn: true)]).count, 1)
    }

    func testAResultCountsOnItsOwnDayAlsoAfterFlying() {
        // Monday 21:00 in New York is Tuesday in Amsterdam: the day in its id is what counts.
        let late = result(monday, hour: 21)
        XCTAssertEqual(unreported(due([1, 1], zone: "Europe/Amsterdam"), [late]).map(\.id), ["unreported-0:20270112"])
    }

    func testACancelledClassNeedsNoResult() {
        func cancellation(_ votes: [String]) -> Cancellation {
            let start = at(2027, 1, 11, 10), asked = at(2027, 1, 11, 9)
            let challenge = votes.isEmpty ? nil : Cancellation.Challenge(challengerID: votes[0], challengedAt: asked, votes: votes.map {
                .init(memberID: $0, keepCancellation: false, votedAt: asked)
            })
            return Cancellation(id: "c", posterID: "sam", sessionID: "bio:20270111", classID: "bio", classLabel: "Bio", scheduledStart: start,
                                scheduledEnd: start.adding(minutes: 50), postedAt: at(2027, 1, 11, 8), challenge: challenge)
        }
        XCTAssertEqual(unreported(due([1]), cancellations: [cancellation([])]).count, 0)
        XCTAssertEqual(unreported(due([1]), cancellations: [cancellation(["jo"])]).count, 0, "still being voted on")
        XCTAssertEqual(unreported(due([1]), cancellations: [cancellation(["jo", "ria"])]).count, 1, "voted down")
    }

    // MARK: What is never charged

    func testNothingBeforeJoining() {
        XCTAssertEqual(unreported(due([1, 1, 1]), joinedAt: at(2027, 1, 12, 23)).map(\.id), ["unreported-0:20270112", "unreported-0:20270113"])
    }

    func testNothingFromBeforeTheSummariesThatAreHere() {
        let next = CalendarDay(year: 2027, month: 1, day: 16)   // a Saturday
        XCTAssertEqual(unreported(due([1, 1, 1], from: next), since: at(2027, 1, 18)).map(\.id), ["unreported-0:20270118"])
    }

    func testNothingWhenTheTimetableCouldntBeRead() {
        XCTAssertTrue(unreported(due([])).isEmpty)
    }

    func testOnlyTheDaysThatWereShared() {
        let all = unreported(due(Array(repeating: 1, count: 35)))
        XCTAssertEqual(all.count, 35)
        XCTAssertEqual(all.last?.id, "unreported-0:20270214")
    }

    func testRunningAgainMovesTheCountToToday() {
        // Closed since Monday; back on Thursday. What Monday to Wednesday became is up to that phone's own results.
        let before = due([1, 1, 1, 1, 1])
        XCTAssertEqual(unreported(before).count, 5)
        let after = due([1, 1], from: monday.adding(days: 3)).following(before)
        XCTAssertEqual(unreported(after, [result(monday, status: .missed)]).map(\.id), ["unreported-0:20270114", "unreported-0:20270115"],
                       "Tuesday's result is lost: not counted, on friends' phones neither (D49)")
    }

    // MARK: 35 days of silence

    func testAwayFromTheThirtyFifthDayOn() {
        let d = due([1])
        XCTAssertFalse(d.isAway(at: at(2027, 2, 14, 23, 59)))
        XCTAssertTrue(d.isAway(at: at(2027, 2, 15)))
        XCTAssertFalse(due([1], zone: "Pacific/Honolulu").isAway(at: at(2027, 2, 15)), "there it's still the day before")
    }

    func testBackAgain() {
        let back = monday.adding(days: 50)
        let d = due([1], from: back).following(due([1]))
        XCTAssertEqual(d.absences, [.init(first: monday.adding(days: 35), back: back)])
        XCTAssertFalse(d.isAway(at: at(2027, 2, 14, 12)))
        XCTAssertTrue(d.isAway(at: at(2027, 2, 21, 23)), "a week that ended while they were away stays as it was")
        XCTAssertFalse(d.isAway(at: at(2027, 3, 2, 12)))
        XCTAssertEqual(due([2], from: back).following(d).absences, d.absences, "the same day again")
    }

    func testAShortSilenceIsNoAbsence() {
        XCTAssertEqual(due([1], from: monday.adding(days: 35)).following(due([1])).absences, [])
        XCTAssertEqual(due([1], from: monday.adding(days: -3)).following(due([1])).absences, [], "the phone's clock went back")
        XCTAssertEqual(due([1]).following(nil), due([1]))
    }

    func testAClockSetAheadAndBackLeavesNothing() {
        let before = due([1, 1])
        let ahead = due([], from: monday.adding(days: 60)).following(before)
        XCTAssertEqual(ahead.absences.count, 1)
        let right = due([1, 2], from: monday.adding(days: 1)).following(ahead)
        XCTAssertEqual(right, due([1, 2], from: monday.adding(days: 1)), "neither the absence, nor the day or the classes")
        XCTAssertFalse(right.isAway(at: at(2027, 1, 12, 9)))
        // A real one from before stays.
        let real = DueClasses.Absence(first: monday.adding(days: -20), back: monday.adding(days: -5))
        let again = due([1], from: monday.adding(days: 1)).following(due([], from: monday.adding(days: 60)).following(due([1], absences: [real])))
        XCTAssertEqual(again.absences, [real])
    }

    func testAPhoneWithAWrongClockIsNotTrusted() {
        let server = at(2027, 1, 11, 12)
        for hours in [0, 11, -11] as [Double] { XCTAssertTrue(DueClasses.canTrust(server.adding(hours: hours), server: server)) }
        for hours in [13, -13, 960, -960] as [Double] { XCTAssertFalse(DueClasses.canTrust(server.adding(hours: hours), server: server)) }
    }

    func testOnlyAbsencesThatAreStillNeededAreShared() {
        let term = TermRange(id: "t", name: "Bio", start: at(2027, 1, 4), end: at(2027, 5, 1))
        let old = TermRange(id: "o", name: "Art", start: at(2026, 9, 1), end: at(2026, 12, 12))
        let next = TermRange(id: "n", name: "Chem", start: at(2027, 9, 1), end: at(2027, 12, 12))
        func since(_ now: Date, _ terms: [TermRange]) -> CalendarDay { DueClasses.neededSince(now, terms: terms, calendar: newYork) }
        XCTAssertEqual(since(at(2027, 3, 10), [term, old, next]), CalendarDay(year: 2027, month: 1, day: 4), "this semester")
        XCTAssertEqual(since(at(2027, 3, 10), []), CalendarDay(year: 2027, month: 3, day: 1), "last week, for its recap")
        XCTAssertEqual(since(at(2027, 3, 8, 9), []), CalendarDay(year: 2027, month: 2, day: 22), "Monday morning: elsewhere that is still going on")
        XCTAssertEqual(since(at(2027, 5, 9), [term]), CalendarDay(year: 2027, month: 1, day: 4), "its yearbook still follows changes")
        XCTAssertEqual(since(at(2027, 5, 12), [term]), CalendarDay(year: 2027, month: 5, day: 3))

        let last = DueClasses.Absence(first: monday.adding(days: -60), back: monday.adding(days: -20))
        let this = DueClasses.Absence(first: monday.adding(days: -9), back: monday.adding(days: -1))
        XCTAssertEqual(due([1]).following(due([1], absences: [last, this]), neededSince: CalendarDay(year: 2027, month: 1, day: 4)).absences, [this])
    }

    func testOldAbsencesGo() {
        var d = due([1])
        for i in 1...20 { d = due([1], from: monday.adding(days: 40 * i)).following(d) }
        XCTAssertEqual(d.absences.count, DueClasses.maxAbsences)
        XCTAssertEqual(d.absences.last?.back, monday.adding(days: 800))
    }

    // MARK: The bet

    private func recap(away: Set<String>) -> Recap {
        let week = DateInterval(start: at(2027, 1, 11), end: at(2027, 1, 18))
        let sessions = ["jo", "sam", "ria"].enumerated().flatMap { i, who in
            (0..<3).map { d in session(at(2027, 1, 11 + d, 10), status: d < i ? .missed : .verified, member: who) }
        }
        return Recaps.build(period: .week, interval: week, memberIDs: ["jo", "sam", "ria"], sessions: sessions, agreementText: "buys coffee",
                            inTheBet: ["jo", "sam", "ria"], away: away, calendar: newYork, at: later)
    }

    func testWhoeverIsAwaySitsOut() {
        XCTAssertEqual(recap(away: []).stake?.onTheHook, ["ria"])
        let r = recap(away: ["ria"])
        XCTAssertEqual(r.stake?.onTheHook, ["sam"])
        XCTAssertEqual(r.stake?.sittingOut, ["ria"])
        XCTAssertEqual(r.stake?.away, ["ria"], "and why")
        XCTAssertEqual(recap(away: []).stake?.away, [])
        XCTAssertEqual(recap(away: ["ria", "sam"]).stake?.onTheHook, [], "nobody to compare with")
    }

    func testNoFullTermWhileAClassIsUnknown() {
        let term = TermRange(id: "t", name: "Term", start: at(2027, 1, 11), end: at(2027, 1, 16))
        func full(_ sessions: [SessionSummary]) -> Bool {
            Badges.earned(by: "sam", sessions: sessions, terms: [term], calendar: newYork, at: at(2027, 2, 1)).contains { $0.kind == .fullTerm }
        }
        XCTAssertTrue(full([result(monday)]))
        XCTAssertFalse(full([result(monday)] + unreported(due([1, 1]), [result(monday)])))
    }

    // MARK: Saved and old data

    func testAMemberWithoutOrWithAnUnreadableNumber() throws {
        let old = try JSONDecoder().decode(Member.self, from: Data(#"{"id":"sam","displayName":"Sam"}"#.utf8))
        XCTAssertNil(old.due)
        let odd = try JSONDecoder().decode(Member.self, from: Data(#"{"id":"sam","displayName":"Sam","due":"x"}"#.utf8))
        XCTAssertNil(odd.due)
        let d = due([1, 2], absences: [.init(first: monday, back: monday.adding(days: 1))])
        XCTAssertEqual(try JSONDecoder().decode(DueClasses.self, from: JSONEncoder().encode(d)), d)
    }
}

/// When shared photos leave the database (D43).
final class PhotoCleanupTests: XCTestCase {
    private func due(_ takenAt: Date, now: Date, done: Set<String> = [], waiting: Set<String> = []) -> [String] {
        PhotoCleanup.due([(sharedID: "p", takenAt: takenAt)], done: done, waiting: waiting, now: now, calendar: newYork)
    }

    func testMineStayUntilTheWeekAfterIsOverEverywhere() {
        // Taken in the week of Mon 11 Jan 2027. Its recap is there until Mon 25 Jan.
        for taken in [at(2027, 1, 11), at(2027, 1, 17, 23, 59)] {
            XCTAssertEqual(due(taken, now: at(2027, 1, 24, 23)), [])
            XCTAssertEqual(due(taken, now: at(2027, 1, 26, 11, 59)), [])
            XCTAssertEqual(due(taken, now: at(2027, 1, 26, 12)), ["p"])
        }
        XCTAssertEqual(due(at(2027, 1, 18), now: at(2027, 1, 26, 12)), [], "the next week's")
    }

    func testNotTwiceAndNotWhileItsStillOnItsWay() {
        let taken = at(2027, 1, 11), now = at(2027, 3, 1)
        XCTAssertEqual(due(taken, now: now), ["p"])
        XCTAssertEqual(due(taken, now: now, done: ["p"]), [])
        XCTAssertEqual(due(taken, now: now, waiting: ["p"]), [])
    }

    func testAnybodysOnlyAfterTheirRecap() {
        // The latest any photo of a week can be needed: until the week after it is over.
        let monday = at(2027, 1, 11)
        XCTAssertLessThan(PhotoCleanup.anyonesBefore(at(2027, 1, 25)), monday)
        XCTAssertEqual(PhotoCleanup.anyonesBefore(at(2027, 1, 26)), monday)
    }
}
