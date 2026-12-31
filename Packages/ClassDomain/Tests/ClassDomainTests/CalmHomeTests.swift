import XCTest
@testable import ClassDomain

final class CalmHomeTests: XCTestCase {
    private let bio = PlannedClass(id: "bio:20260908", classID: "bio", classLabel: "BIO 201",
                                   scheduledStart: at(2026, 9, 8, 9), scheduledEnd: at(2026, 9, 8, 10))

    private func moment(hasCrew: Bool = true, classOn: String? = nil, taken: HomeMoment.Taken? = nil, recapWeek: Int? = nil,
                        timetable: TimetableState? = nil, day: HomeMoment.Day? = nil, hasCounted: Bool = true) -> HomeMoment {
        HomeMoment.decide(hasCrew: hasCrew, classOn: classOn, taken: taken, recapWeek: recapWeek,
                          timetable: timetable ?? .has(next: bio), day: day, hasCounted: hasCounted)
    }

    // MARK: The line at the top

    func testAClassThatIsOnGoesBeforeEverything() {
        XCTAssertEqual(moment(classOn: "BIO 201", recapWeek: 51, day: .init(went: 1, classes: 1, unanswered: 0)), .classIsOn(label: "BIO 201"))
        XCTAssertEqual(moment(hasCrew: false, classOn: "BIO 201"), .classIsOn(label: "BIO 201"), "the photo is mine, also without a Crew")
    }

    func testMyPhotoOfTheClassThatIsOnComesNext() {
        let taken = HomeMoment.Taken(label: "BIO 201", at: at(2026, 9, 8, 9, 4))
        XCTAssertEqual(moment(taken: taken, recapWeek: 51), .photoIsIn(label: "BIO 201", at: taken.at))
    }

    func testTheRecapGoesBeforeTheDay() {
        XCTAssertEqual(moment(recapWeek: 51, timetable: TimetableState.none, day: .init(went: 1, classes: 2, unanswered: 0)), .weekIsOver(week: 51))
    }

    func testClassesAreAskedForOnlyWithoutATimetable() {
        XCTAssertEqual(moment(timetable: TimetableState.none), .needsClasses(newTerm: false))
        XCTAssertEqual(moment(timetable: .over), .needsClasses(newTerm: true))
        XCTAssertEqual(moment(timetable: .unknown), .unreadable, "not an empty timetable")
        XCTAssertEqual(moment(timetable: .has(next: nil)), .nothingComing)
        XCTAssertEqual(moment(hasCrew: false, timetable: TimetableState.none), .noCrew)
    }

    func testTheDayIsDoneOnlyWithClassesInIt() {
        let day = HomeMoment.Day(went: 2, classes: 3, unanswered: 1)
        XCTAssertEqual(moment(day: day), .dayIsDone(day))
        XCTAssertEqual(moment(day: .init(went: 0, classes: 0, unanswered: 0)), .next(bio, isFirst: false))
        XCTAssertEqual(moment(hasCounted: false), .next(bio, isFirst: true))
    }

    // MARK: The line at the bottom

    private func spot(isExample: Bool = false, _ questions: HomeSpot.Questions = .init(), moment: HomeMoment? = nil, frameAsks: Bool = false,
                      invite: String? = nil, alreadyIn: [String] = [], newBadge: BadgeKind? = nil, race: Race = .ahead) -> HomeSpot {
        HomeSpot.decide(isExample: isExample, questions: questions, moment: moment ?? .next(bio, isFirst: false), frameAsks: frameAsks,
                        invite: invite, alreadyIn: alreadyIn, newBadge: newBadge, next: bio, race: race)
    }

    func testOneQuestionAfterTheOther() {
        var q = HomeSpot.Questions(vote: true, bet: true, season: true, addClasses: true, location: true)
        XCTAssertEqual(spot(q), .vote)
        q.vote = false
        XCTAssertEqual(spot(q), .bet)
        q.bet = false
        XCTAssertEqual(spot(q), .season)
        q.season = false
        XCTAssertEqual(spot(q), .addClasses)
        q.addClasses = false
        XCTAssertEqual(spot(q), .location)
        q.location = false
        XCTAssertEqual(spot(q), .race)
    }

    func testAQuestionGoesBeforeAllNews() {
        let moments: [HomeMoment] = [.classIsOn(label: "BIO"), .photoIsIn(label: "BIO", at: bio.scheduledStart), .weekIsOver(week: 3), .unreadable,
                                     .dayIsDone(.init(went: 1, classes: 1, unanswered: 0)), .next(bio, isFirst: true), .nothingComing]
        for m in moments {
            XCTAssertEqual(spot(.init(vote: true), moment: m, invite: "a", alreadyIn: ["jo"], newBadge: .perfectWeek), .vote, "\(m)")
            XCTAssertEqual(spot(.init(bet: true), moment: m, frameAsks: true, invite: "a"), .bet, "\(m)")
        }
    }

    func testMadeUpPeopleAreAlwaysSaidToBe() {
        XCTAssertEqual(spot(isExample: true, .init(vote: true)), .examples)
    }

    /// An empty Home has one next step.
    func testAButtonInTheFrameIsTheOnlyStep() {
        XCTAssertEqual(spot(.init(addClasses: true), moment: .needsClasses(newTerm: false), frameAsks: true, invite: "a"), .nothing)
        XCTAssertEqual(spot(moment: .classIsOn(label: "BIO"), invite: "a", race: .alone), .nothing)
        XCTAssertEqual(spot(moment: .noCrew, frameAsks: true), .nothing)
        XCTAssertEqual(spot(moment: .next(bio, isFirst: true), invite: "a", race: .alone), .invite(crewID: "a"))
        XCTAssertEqual(spot(moment: .next(bio, isFirst: true), race: .alone), .race, "the invite is on its way")
    }

    func testWhatTheMomentHasToSay() {
        XCTAssertEqual(spot(moment: .classIsOn(label: "BIO"), alreadyIn: ["jo"]), .alreadyIn(memberIDs: ["jo"]))
        XCTAssertEqual(spot(moment: .classIsOn(label: "BIO")), .race)
        XCTAssertEqual(spot(moment: .photoIsIn(label: "BIO", at: bio.scheduledStart), newBadge: .perfectWeek), .newBadge(.perfectWeek))
        XCTAssertEqual(spot(moment: .weekIsOver(week: 2)), .coming(bio))
        XCTAssertEqual(spot(moment: .dayIsDone(.init(went: 1, classes: 1, unanswered: 0))), .coming(bio))
        XCTAssertEqual(spot(race: .unknown), .nothing)
    }

    // MARK: The race

    private func line(_ id: String, _ went: Int, of counted: Int) -> ScoreLine {
        ScoreLine(memberID: id, attendedCount: went, countedCount: counted, pendingCount: 0, minutesPresent: 0)
    }

    private func race(_ lines: [ScoreLine]) -> Race {
        let board = lines.map { line -> LeaderboardEntry in
            let better = lines.filter { other in
                if case .ahead? = Standings.gap(other, line) { return true } else { return false }
            }
            return LeaderboardEntry(rank: better.count + 1, score: line)
        }
        return Race.decide(Standings.standing(of: "me", in: board), board: lines, memberCount: lines.count)
    }

    func testTheRaceInWords() {
        func words(_ r: Race) -> String { r.words(crew: "Lab Rats") { $0.capitalized } }
        XCTAssertEqual(words(race([line("me", 9, of: 9), line("jo", 8, of: 9)])), "You’re ahead in Lab Rats")
        XCTAssertEqual(words(race([line("jo", 9, of: 9), line("me", 8, of: 9)])), "Right behind Jo in Lab Rats", "last of two isn’t called last")
        XCTAssertEqual(words(race([line("jo", 9, of: 9), line("me", 8, of: 9), line("ria", 2, of: 9)])), "Right behind Jo in Lab Rats")
        XCTAssertEqual(words(race([line("jo", 9, of: 9), line("ria", 8, of: 9), line("me", 2, of: 9)])), "Ria is the next to catch in Lab Rats")
        XCTAssertEqual(words(race([line("jo", 8, of: 9), line("me", 8, of: 9)])), "Level with Jo in Lab Rats")
        XCTAssertTrue(words(race([line("jo", 8, of: 9), line("me", 8, of: 9), line("ria", 8, of: 9)])).hasSuffix("and 1 more in Lab Rats"))
        XCTAssertEqual(words(race([line("jo", 8, of: 9), line("me", 0, of: 0)])), "None of your classes count yet in Lab Rats")
        XCTAssertEqual(words(race([line("jo", 0, of: 0), line("me", 0, of: 0)])), "Nobody has a class yet in Lab Rats")
        XCTAssertEqual(words(race([line("me", 3, of: 3)])), "Lab Rats is just you so far")
        XCTAssertEqual(words(.unknown), "")
    }

    func testNoRaceIsClaimedWhileTheMembersArentKnown() {
        XCTAssertEqual(Race.decide(nil, board: [], memberCount: 0), .unknown)
        XCTAssertEqual(Race.decide(nil, board: [], memberCount: 3), .unknown)
    }

    func testTheRaceHasNoNumber() {
        let all: [Race] = [.ahead, .behind(memberID: "jo"), .last(nextUp: "jo"), .level(memberID: "jo", others: 0), .alone, .notYet(anyone: true), .notYet(anyone: false)]
        for r in all { XCTAssertNil(r.words(crew: "Lab Rats") { $0 }.rangeOfCharacter(from: .decimalDigits), "\(r)") }
    }

    // MARK: The list of Crews

    func testTheDotIsForAnotherCrew() {
        let new = CrewNews(newPhotos: 2, asksMe: false), asks = CrewNews(newPhotos: 0, asksMe: true), none = CrewNews(newPhotos: 0, asksMe: false)
        XCTAssertTrue(CrewNews.showsDot(["a": none, "b": new], shown: "a"))
        XCTAssertTrue(CrewNews.showsDot(["a": none, "b": asks], shown: "a"))
        XCTAssertFalse(CrewNews.showsDot(["a": new, "b": none], shown: "a"), "what this one has is on screen")
        XCTAssertFalse(CrewNews.showsDot(["a": new], shown: "a"))
    }

    func testEachCrewSaysWhatItHas() {
        XCTAssertEqual(CrewNews(newPhotos: 2, asksMe: false).words(isShown: true), "You’re here")
        XCTAssertEqual(CrewNews(newPhotos: 1, asksMe: false).words(isShown: false), "1 new photo")
        XCTAssertEqual(CrewNews(newPhotos: 2, asksMe: true).words(isShown: false), "Has a question for you, 2 new photos")
        XCTAssertEqual(CrewNews(newPhotos: 0, asksMe: true).words(isShown: false), "Has a question for you")
        XCTAssertEqual(CrewNews(newPhotos: 0, asksMe: false).words(isShown: false), "Nothing new")
    }

    /// Before the update Home could be on "All", which is no Crew at all.
    func testThereIsAlwaysOneCrew() {
        XCTAssertEqual(ShownCrew.decide(saved: nil, mine: ["a", "b"]), "a")
        XCTAssertEqual(ShownCrew.decide(saved: "b", mine: ["a", "b"]), "b")
        XCTAssertEqual(ShownCrew.decide(saved: "left", mine: ["a", "b"]), "a")
        XCTAssertNil(ShownCrew.decide(saved: "a", mine: []))
    }

    // MARK: The Board

    func testTheBoardsOneLine() {
        let jo = line("jo", 9, of: 9), me = line("me", 8, of: 9)
        XCTAssertEqual(BoardNote.decide(seasonWaits: true, isLate: true, isAlone: false, board: [jo, me]), .seasonWaits)
        XCTAssertEqual(BoardNote.decide(seasonWaits: false, isLate: true, isAlone: false, board: [jo, me]), .late)
        XCTAssertEqual(BoardNote.decide(seasonWaits: false, isLate: false, isAlone: false, board: [jo, me]), .perfect(memberID: "jo"))
        XCTAssertEqual(BoardNote.decide(seasonWaits: false, isLate: false, isAlone: false, board: [line("jo", 2, of: 2), me]), .endsSunday, "too early to say")
        XCTAssertEqual(BoardNote.decide(seasonWaits: false, isLate: false, isAlone: false, board: [jo, line("me", 9, of: 9)]), .endsSunday)
        XCTAssertEqual(BoardNote.decide(seasonWaits: false, isLate: false, isAlone: true, board: [line("me", 9, of: 9)]), .alone)
    }

    // MARK: Badges

    func testOnlyTheClosestBadge() {
        func shelf(_ goals: [BadgeShelf.Goal]) -> BadgeShelf { BadgeShelf(earned: [], stillToGet: goals) }
        let far = BadgeShelf.Goal(kind: BadgeKind.allCases[0], progress: .classes(done: 2, of: 10))
        let near = BadgeShelf.Goal(kind: BadgeKind.allCases[1], progress: .classes(done: 12, of: 16))
        let vague = BadgeShelf.Goal(kind: BadgeKind.allCases[2], progress: nil)
        XCTAssertEqual(shelf([vague, far, near]).closest, near)
        XCTAssertEqual(shelf([vague]).closest, vague)
        XCTAssertNil(shelf([]).closest)
    }
}
