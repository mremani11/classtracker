import XCTest
@testable import ClassDomain

final class CalmHomeTests: XCTestCase {
    private let bio = PlannedClass(id: "bio:20260908", classID: "bio", classLabel: "BIO 201",
                                   scheduledStart: at(2026, 9, 8, 9), scheduledEnd: at(2026, 9, 8, 10))

    private func moment(hasCrew: Bool = true, classOn: String? = nil, taken: HomeMoment.Taken? = nil, recapWeek: Int? = nil,
                        timetable: TimetableState? = nil, day: HomeMoment.Day? = nil, hasCounted: Bool? = true) -> HomeMoment {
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

    /// While the week loads nobody can say that this will be somebody's first photo ever.
    func testTheFirstPhotoIsOnlyPromisedToWhoSurelyHasNone() {
        XCTAssertEqual(moment(hasCounted: false), .next(bio, isFirst: true))
        XCTAssertEqual(moment(hasCounted: true), .next(bio, isFirst: false))
        XCTAssertEqual(moment(hasCounted: nil), .next(bio, isFirst: false))
    }

    func testTheDayIsDoneOnceEveryClassIsOver() {
        func day(_ marks: ClassMark...) -> HomeMoment.Day? {
            HomeMoment.Day(finished: marks.enumerated().map {
                CalendarClass(id: "\($0.offset)", classID: "bio", label: "BIO", start: bio.scheduledStart, end: bio.scheduledEnd, mark: $0.element)
            })
        }
        XCTAssertNil(day(), "no classes")
        XCTAssertNil(day(.photo, .upcoming))
        XCTAssertEqual(day(.photo, .went, .missed, .unsure), .init(went: 2, classes: 4, unanswered: 1))
        XCTAssertEqual(day(.photo, .off, .noResult), .init(went: 1, classes: 1, unanswered: 0), "what was off or has no result isn't in it")
        XCTAssertNil(day(.off, .noResult))
    }

    // MARK: The line at the bottom

    private func spot(isExample: Bool = false, _ questions: HomeSpot.Questions = .init(), moment: HomeMoment? = nil, frameAsks: Bool = false,
                      invite: String? = nil, alreadyIn: [String] = [], newBadge: BadgeKind? = nil, news: HomeNews? = nil, race: Race = .ahead) -> HomeSpot {
        HomeSpot.decide(isExample: isExample, questions: questions, moment: moment ?? .next(bio, isFirst: false), frameAsks: frameAsks,
                        invite: invite, alreadyIn: alreadyIn, newBadge: newBadge, news: news, next: bio, race: race)
    }

    func testOneQuestionAfterTheOther() {
        var q = HomeSpot.Questions(vote: true, bet: true, season: true, signing: true, addClasses: true, location: true)
        XCTAssertEqual(spot(q), .vote)
        q.vote = false
        XCTAssertEqual(spot(q), .bet)
        q.bet = false
        XCTAssertEqual(spot(q), .season)
        q.season = false
        XCTAssertEqual(spot(q), .signing)
        q.signing = false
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
            XCTAssertEqual(spot(.init(vote: true), moment: m, invite: "a", alreadyIn: ["jo"], newBadge: .perfectWeek, news: .bet(from: nil)), .vote, "\(m)")
            XCTAssertEqual(spot(.init(bet: true), moment: m, frameAsks: true, invite: "a", news: .bet(from: nil)), .bet, "\(m)")
            XCTAssertEqual(spot(.init(signing: true), moment: m, frameAsks: true, news: .bet(from: nil)), .signing, "\(m)")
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

    func testWhoIsAloneIsAskedToInvite() {
        XCTAssertEqual(HomeSpot.invite(crewID: "a", memberCount: 1, isInvited: false), "a")
        XCTAssertNil(HomeSpot.invite(crewID: "a", memberCount: 1, isInvited: true))
        XCTAssertNil(HomeSpot.invite(crewID: "a", memberCount: 2, isInvited: false))
        XCTAssertNil(HomeSpot.invite(crewID: "a", memberCount: 0, isInvited: false), "an unknown member count isn't alone")
        XCTAssertNil(HomeSpot.invite(crewID: nil, memberCount: 1, isInvited: false))
    }

    func testAnUnreadableTimetableStillInvites() {
        let unreadable = moment(timetable: .unknown)
        XCTAssertEqual(unreadable, .unreadable)
        XCTAssertEqual(spot(moment: unreadable, invite: "a", race: .alone), .invite(crewID: "a"))
    }

    func testTheLatestBadgeOfThisClass() {
        let start = bio.scheduledStart
        func badge(_ kind: BadgeKind, _ minutes: Double) -> Badge {
            Badge(kind: kind, classID: "bio", classLabel: "BIO 201", earnedAt: start.addingTimeInterval(minutes * 60), periodStart: start)
        }
        let old = badge(.tenStreak, -60), first = badge(BadgeKind.allCases[1], 0), last = badge(BadgeKind.allCases[2], 5)
        XCTAssertEqual(HomeSpot.newBadge([last, old, first], since: start), last.kind)
        XCTAssertEqual(HomeSpot.newBadge([old, first], since: start), first.kind)
        XCTAssertNil(HomeSpot.newBadge([old], since: start))
    }

    // MARK: Already in

    private func photo(_ member: String, _ minutes: Double, session: String? = nil) -> StoryPhoto {
        let at = bio.scheduledStart.addingTimeInterval(minutes * 60)
        return StoryPhoto(crewID: "a", item: FeedItem(id: "\(member)\(minutes)", memberID: member, createdAt: at,
                                                      kind: .photo(photoID: "\(member)\(minutes)", sessionID: session, caption: nil)))!
    }

    private func session(_ id: String, _ member: String, _ label: String, startsIn minutes: Double = 0) -> SessionSummary {
        let start = bio.scheduledStart.addingTimeInterval(minutes * 60)
        return SessionSummary(id: id, memberID: member, classID: id, classLabel: label, scheduledStart: start,
                              scheduledEnd: start.addingTimeInterval(3600), minutesPresent: 50, status: .verified)
    }

    private func alreadyIn(_ photos: [StoryPhoto], _ sessions: [SessionSummary] = []) -> [String] {
        HomeSpot.alreadyIn(photos, sessions: sessions, label: "BIO 201", start: bio.scheduledStart, end: bio.scheduledEnd, me: "me")
    }

    func testAlreadyInIsThisClassOnly() {
        let sessions = [session("1", "jo", "Bio201"), session("2", "ria", "STAT 230"), session("3", "kim", "BIO 201", startsIn: -120)]
        XCTAssertEqual(alreadyIn([photo("ria", 1, session: "2"), photo("jo", 3, session: "1"), photo("kim", 2, session: "3")], sessions), ["jo"],
                       "another class now, and this one two hours ago, don't count")
        XCTAssertEqual(alreadyIn([photo("jo", -5, session: "1")], sessions), ["jo"], "taken just before it started")
    }

    func testAPhotoThatDoesntSayItsClassCountsDuringTheClass() {
        XCTAssertEqual(alreadyIn([photo("jo", 5), photo("ria", -5), photo("kim", 61)]), ["jo"])
        XCTAssertEqual(alreadyIn([photo("jo", 5, session: "gone")]), ["jo"], "its class isn't here (yet)")
        XCTAssertEqual(alreadyIn([photo("jo", 5, session: "2")], [session("2", "ria", "STAT 230")]), ["jo"], "somebody else's class says nothing")
    }

    func testAlreadyInNamesEachFriendOnceAndNeverMe() {
        XCTAssertEqual(alreadyIn([photo("ria", 9), photo("me", 1), photo("jo", 4), photo("jo", 6)]), ["jo", "ria"])
    }

    // MARK: A new bet or season

    private func agreed(_ id: String, _ change: SettingProposal.Change, closed: Date?, from: Date? = nil,
                        outcome: SettingProposal.Outcome = .agreed) -> SettingProposal {
        SettingProposal(id: id, proposerID: "jo", createdAt: at(2026, 9, 7), change: change, acceptedBy: ["jo"], outcome: outcome,
                        closedAt: closed, effectiveFrom: from)
    }

    func testNewsIsTheLatestChangeOfThisWeek() {
        let now = at(2026, 9, 10, 12), monday = at(2026, 9, 14)
        let bet = agreed("b", .agreement(text: "sings"), closed: at(2026, 9, 8, 12), from: monday)
        let season = agreed("s", .season(nil), closed: at(2026, 9, 9, 12), from: at(2026, 9, 9))
        XCTAssertEqual(HomeNews.latest([bet, season], at: now, calendar: newYork), .season(from: nil), "it started already")
        XCTAssertEqual(HomeNews.latest([bet], at: now, calendar: newYork), .bet(from: monday))
        XCTAssertNil(HomeNews.latest([bet], at: monday, calendar: newYork), "a new week, like the feed")
        XCTAssertNil(HomeNews.latest([agreed("o", .season(nil), closed: nil, outcome: .open)], at: now, calendar: newYork))
    }

    func testNewsGoesBelowEveryStepAndAboveTheRace() {
        let news = HomeNews.bet(from: nil)
        XCTAssertEqual(spot(news: news), .news(news))
        XCTAssertEqual(spot(moment: .dayIsDone(.init(went: 1, classes: 1, unanswered: 0)), news: news), .news(news))
        XCTAssertEqual(spot(moment: .classIsOn(label: "BIO"), news: news), .news(news))
        XCTAssertEqual(spot(moment: .needsClasses(newTerm: false), frameAsks: true, news: news), .news(news))
        XCTAssertEqual(spot(moment: .classIsOn(label: "BIO"), alreadyIn: ["jo"], news: news), .alreadyIn(memberIDs: ["jo"]))
        XCTAssertEqual(spot(invite: "a", news: news), .invite(crewID: "a"))
        XCTAssertEqual(spot(moment: .noCrew, news: news), .nothing)
    }

    // MARK: Where my photo is

    func testWhereMyPhotoIs() {
        func words(_ having: [String], waiting: Set<String> = [], loaded: Bool = true, sending: Bool = false) -> String {
            PhotoPlace.decide(shown: "b", having: having, waiting: waiting, isShownLoaded: loaded, isSending: sending)
                .words(shown: "Roomies") { ["a": "Lab Rats", "b": "Roomies", "c": "Gym"][$0] ?? $0 }
        }
        XCTAssertEqual(words(["a", "b"]), "Sent to Roomies")
        XCTAssertEqual(words(["a", "b"], waiting: ["b"]), "On its way to Roomies")
        XCTAssertEqual(words(["a"]), "Sent to Lab Rats, not to Roomies")
        XCTAssertEqual(words(["a", "c"]), "Sent to Lab Rats and Gym, not to Roomies")
        XCTAssertEqual(words(["a"], loaded: false), "Sent to Lab Rats", "Roomies may have it")
        XCTAssertEqual(words(["a"], waiting: ["a"]), "On its way to Lab Rats")
        XCTAssertEqual(words([]), "Saved on this iPhone")
        XCTAssertEqual(words([], sending: true), "On its way")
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
        let unknown = CrewNews(newPhotos: 0, asksMe: false, knowsQuestions: false)
        XCTAssertEqual(unknown.words(isShown: false), "No new photos", "a question there may not have loaded")
        XCTAssertEqual(CrewNews(newPhotos: 1, asksMe: false, knowsQuestions: false).words(isShown: false), "1 new photo")
    }

    func testARecapThatWaitsInAnotherCrewIsSaid() {
        let recap = CrewNews(newPhotos: 0, asksMe: false, knowsQuestions: false, recapWaits: true)
        XCTAssertTrue(CrewNews.showsDot(["a": CrewNews(newPhotos: 0, asksMe: false), "b": recap], shown: "a"))
        XCTAssertEqual(recap.words(isShown: false), "Last week’s recap")
        XCTAssertEqual(CrewNews(newPhotos: 1, asksMe: false, recapWaits: true).words(isShown: false), "Last week’s recap, 1 new photo")
        XCTAssertEqual(CrewNews(newPhotos: 0, asksMe: true, recapWaits: true).words(isShown: false),
                       "Has a question for you, last week’s recap")
    }

    /// The phone has only this week of a Crew that isn't on screen: my own classes tell that there is a recap.
    func testWhetherAnotherCrewHasARecap() {
        let lastWeek = DateInterval(start: at(2026, 9, 7), end: at(2026, 9, 14)), monday = at(2026, 9, 14, 9)
        func mine(_ start: Date, _ status: SessionStatus = .verified) -> SessionSummary {
            SessionSummary(id: "s", memberID: "me", classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                           scheduledEnd: start.addingTimeInterval(3600), minutesPresent: 60, status: status)
        }
        func waits(_ sessions: [SessionSummary], joinedAt: Date? = nil, watched: Date? = nil, at now: Date) -> Bool {
            CrewNews.recapWaits(lastWeek: lastWeek, mine: sessions, joinedAt: joinedAt, watched: watched, at: now)
        }
        let tuesday = mine(at(2026, 9, 8, 9))
        XCTAssertTrue(waits([tuesday], at: monday))
        XCTAssertTrue(waits([mine(at(2026, 9, 8, 9), .missed)], at: monday), "a missed class counts too")
        XCTAssertTrue(waits([tuesday], watched: at(2026, 8, 31), at: monday), "I watched the one before")
        XCTAssertFalse(waits([tuesday], watched: lastWeek.start, at: monday))
        XCTAssertFalse(waits([tuesday], at: at(2026, 9, 16, 9)), "from Wednesday on Home doesn't have it either")
        XCTAssertFalse(waits([tuesday], joinedAt: at(2026, 9, 10), at: monday), "I wasn't in the Crew yet")
        XCTAssertFalse(waits([mine(at(2026, 9, 14, 8))], at: monday), "this week's class")
        XCTAssertFalse(waits([], at: monday))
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

    func testTheNoteSaysWhichBetStartsLater() {
        let monday = at(2026, 9, 14), coming = agreed("b", .agreement(text: "sings"), closed: at(2026, 9, 8), from: monday)
        func note(_ now: String, _ upcoming: [SettingProposal]) -> Bet.Paper? {
            GroupSettings(agreement: Agreement(text: now), season: nil, upcoming: upcoming).betOnTheNote()
        }
        XCTAssertEqual(note("buys coffee", [coming]), .init(text: "buys coffee", isComing: false, otherText: nil, changesOn: nil))
        XCTAssertEqual(note("", [coming]), .init(text: "sings", isComing: true, otherText: nil, changesOn: monday))
        XCTAssertNil(note("", [agreed("s", .season(nil), closed: at(2026, 9, 8), from: monday)]))
    }

    // MARK: The way to the photos

    /// Whenever there are photos, one of three leads to them: the frame, the line, or the button.
    func testTheWayToThePhotos() {
        typealias Button = HomePhotosButton
        for offers in [false, true] {
            for line in [false, true] {
                for new in [0, 2] {
                    XCTAssertNil(Button.decide(photos: 5, new: new, frame: .friends, lineOpensThem: line, offersAnother: offers),
                                 "the frame opens them")
                }
            }
            for frame in [Button.Frame.mine, .other] {
                XCTAssertNil(Button.decide(photos: 5, new: 2, frame: frame, lineOpensThem: true, offersAnother: offers), "the line opens them")
                XCTAssertEqual(Button.decide(photos: 5, new: 2, frame: frame, lineOpensThem: false, offersAnother: offers), .new(2))
            }
            XCTAssertEqual(Button.decide(photos: 5, new: 0, frame: .other, lineOpensThem: false, offersAnother: offers), .photos)
            XCTAssertNil(Button.decide(photos: 5, new: 0, frame: .mine, lineOpensThem: false, offersAnother: offers),
                         "my photo opens them, and nothing is new")
        }
    }

    /// Home's Crew has no photo this week: a way in only when another Crew has something to offer (D65).
    func testTheWayToAnotherCrewsPhotos() {
        func crew(_ id: String, _ members: [String]?) -> Stories.CrewPhotos {
            Stories.CrewPhotos(crewID: id, photos: members.map { members in
                Stories.photos([(crewID: id, items: members.map {
                    FeedItem(id: FeedItem.photoID($0), memberID: $0, createdAt: Date(timeIntervalSince1970: 1_797_000_000),
                             kind: .photo(photoID: $0, sessionID: nil, caption: nil))
                })])
            })
        }
        func button(_ roomies: [String]?, _ lab: [String]?) -> HomePhotosButton? {
            let crews = [crew("roomies", roomies), crew("lab", lab)]
            let offer = Stories.nextCrew(after: "roomies", crews: crews, seen: [], me: "me")
            return HomePhotosButton.decide(photos: crews[0].photos?.count, new: 0, frame: .other, lineOpensThem: false, offersAnother: offer != nil)
        }
        XCTAssertEqual(button([], ["me"]), .photos, "my photo went only to the other Crew")
        XCTAssertEqual(button([], ["jo"]), .photos)
        XCTAssertNil(button([], []), "nothing anywhere")
        XCTAssertNil(button([], nil), "nobody knows yet")
        XCTAssertNil(button(nil, ["me"]), "Home's Crew hasn't loaded: that isn't \"none\"")
        XCTAssertNil(button(nil, ["jo"]))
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
