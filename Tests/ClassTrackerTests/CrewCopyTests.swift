import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// The words on Home, Stories, the Board and Me.
final class CrewCopyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_768_298_400) // Tuesday 13 January 2026, 10:00 UTC
    private var utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func line(_ id: String, _ attended: Int, _ counted: Int) -> ScoreLine {
        ScoreLine(memberID: id, attendedCount: attended, countedCount: counted)
    }

    private func standing(_ mine: ScoreLine, _ theirs: ScoreLine) throws -> CrewStanding {
        try XCTUnwrap(Standings.standing(of: mine.memberID, in: Scoring.rank([mine, theirs])))
    }

    /// A Crew card: the Board's own percentages.
    func testTheGapOnACrewCard() throws {
        func card(_ mine: (Int, Int), _ jo: (Int, Int), levelWith: Int = 1) throws -> [String] {
            let s = try standing(line("me", mine.0, mine.1), line("jo", jo.0, jo.1))
            return [CrewCopy.short(s, name: "Jo", levelWith: levelWith), CrewCopy.you(s, name: "Jo", levelWith: levelWith)]
        }
        XCTAssertEqual(try card((8, 9), (9, 9)), ["11% behind Jo", "You’re 11% behind Jo"])
        XCTAssertEqual(try card((4, 5), (5, 6)), ["3% behind Jo", "You’re 3% behind Jo"], "80% and 83%, as shown")
        XCTAssertEqual(try card((9, 9), (7, 9)), ["22% ahead of Jo", "You’re 22% ahead of Jo"])
        XCTAssertEqual(try card((8, 9), (8, 9)), ["Level with Jo", "You’re level with Jo"])
        XCTAssertEqual(try card((4, 8), (3, 6), levelWith: 3), ["Level with Jo and 2 more", "You’re level with Jo and 2 more"])
        XCTAssertEqual(try card((8, 9), (17, 19)), ["Just behind Jo", "You’re just behind Jo"], "both 89%")
        XCTAssertEqual(try card((17, 19), (8, 9)), ["Just ahead of Jo", "You’re just ahead of Jo"])
        XCTAssertEqual(try card((0, 0), (0, 0)), ["No classes yet", "No classes yet"])
        XCTAssertEqual(try card((0, 0), (2, 2)), ["No class counted for you yet", "No class counted for you yet"])
        XCTAssertEqual(try card((2, 2), (0, 0)), ["Jo has no classes yet", "Jo has no classes yet"])
        XCTAssertEqual(CrewCopy.you(nil, name: ""), "Just you so far")
    }

    /// One rule for the rows, the cards and the head to head.
    func testPercentagesOnABoard() {
        func shown(_ scores: (Int, Int)...) -> [String] {
            let lines = scores.enumerated().map { line("\($0.offset)", $0.element.0, $0.element.1) }
            let all = CrewCopy.percents(lines)
            return lines.map { all[$0.memberID] ?? "" }
        }
        XCTAssertEqual(shown((4, 5), (5, 6)), ["80%", "83%"])
        XCTAssertEqual(shown((8, 9), (17, 19), (9, 9)), ["88.9%", "89.5%", "100%"], "not the same number for one who is behind")
        XCTAssertEqual(shown((8, 9), (8, 9), (17, 19)), ["88.9%", "88.9%", "89.5%"], "those who are level still look level")
        XCTAssertEqual(shown((4, 8), (3, 6)), ["50%", "50%"])
        XCTAssertEqual(shown((0, 0), (0, 3), (1, 1)), ["–", "0%", "100%"])
    }

    func testAFriendsPageFromTheirSide() {
        XCTAssertEqual(CrewCopy.ofYou(line("jo", 9, 9), mine: line("me", 8, 9)), "11% ahead of you")
        XCTAssertEqual(CrewCopy.ofYou(line("jo", 8, 9), mine: line("me", 9, 9)), "11% behind you")
        XCTAssertEqual(CrewCopy.ofYou(line("jo", 2, 4), mine: line("me", 1, 2)), "Level with you")
        XCTAssertEqual(CrewCopy.ofYou(line("jo", 0, 0), mine: line("me", 1, 2)), "No classes counted yet")
        XCTAssertEqual(CrewCopy.ofYou(line("jo", 1, 1), mine: line("me", 0, 0)), "")
    }

    /// Several people with my %: the one next to me first.
    @MainActor
    func testWhoImLevelWith() {
        func look(_ lines: [ScoreLine]) -> CrewLook {
            let board = Scoring.rank(lines)
            return CrewLook(id: "a", name: "A", snapshot: nil, sessions: [], board: board, standing: Standings.standing(of: "me", in: board),
                            photos: [], unseen: 0)
        }
        let tied = look([line("me", 2, 2), line("jo", 4, 4), line("ria", 3, 3), line("sam", 1, 2)])
        XCTAssertEqual(Set(tied.levelWith), ["jo", "ria"])
        XCTAssertEqual(tied.levelWith.first, tied.standing?.neighbor?.memberID)
        XCTAssertEqual(look([line("me", 1, 2), line("jo", 2, 2), line("ria", 2, 2)]).levelWith, [])
        XCTAssertEqual(look([line("me", 1, 2)]).levelWith, [])
        XCTAssertEqual(look([line("me", 1, 2)]).gapText, "Just you so far")
    }

    func testTheNoteBetweenTheTwoPhotos() throws {
        let next = (label: "ECON", when: "at 13:00")
        let behind = try standing(line("me", 8, 9), line("jo", 9, 10))
        XCTAssertEqual(CrewCopy.duelNote(behind, nextClass: next, left: 2), "ECON at 13:00 ties it")
        XCTAssertEqual(CrewCopy.duelNote(behind, nextClass: nil, left: 0), "No classes left this week")
        let perfect = try standing(line("me", 8, 9), line("jo", 9, 9))
        XCTAssertEqual(perfect.gap, .behind(1))
        XCTAssertEqual(CrewCopy.duelNote(perfect, nextClass: next, left: 2), "2 left this week", "no class ties 9 of 9")
        XCTAssertEqual(CrewCopy.duelNote(try standing(line("me", 8, 9), line("priya", 10, 12)), nextClass: next, left: 2),
                       "2 left this week", "ahead, by %")
        XCTAssertEqual(CrewCopy.duelNote(try standing(line("me", 9, 9), line("jo", 7, 9)), nextClass: next, left: 2), "2 left this week")
        XCTAssertEqual(CrewCopy.duelNote(try standing(line("me", 0, 0), line("jo", 0, 0)), nextClass: next, left: 2),
                       "Nobody has a class counted yet")
    }

    func testTheNoteWhenSomeonePassesMe() {
        XCTAssertEqual(CrewCopy.passedNote((label: "ECON 101", when: "at 13:00", does: .ties), left: 2), "ECON 101 at 13:00 ties it back up")
        XCTAssertEqual(CrewCopy.passedNote((label: "ECON 101", when: "at 13:00", does: .passes), left: 2), "ECON 101 at 13:00 puts you back ahead")
        XCTAssertEqual(CrewCopy.passedNote(nil, left: 2), "2 left this week")
        XCTAssertEqual(CrewCopy.passedNote(nil, left: 0), "")
    }

    func testAPhotoWhoseClassIsntKnown() {
        XCTAssertEqual(CrewCopy.place("Jo", course: "BIO 201"), "Jo in BIO 201")
        XCTAssertEqual(CrewCopy.place("Jo", course: nil), "Jo, in class")
    }

    func testTheMonthHeadline() {
        XCTAssertEqual(CrewCopy.month(went: 20, counted: 23, isThisMonth: true, name: "May"), "20 of 23 this month")
        XCTAssertEqual(CrewCopy.month(went: 20, counted: 23, isThisMonth: false, name: "May"), "20 of 23 in May")
        XCTAssertEqual(CrewCopy.month(went: 0, counted: 0, isThisMonth: true, name: "May"), "No classes counted yet")
        XCTAssertEqual(CrewCopy.month(went: 0, counted: 0, isThisMonth: false, name: "May"), "No classes in May")
    }

    func testWhatAFriendsPageAddsToTheSquares() {
        func item(_ mark: ClassMark, cancelled: Bool = false, note: String? = nil, endsIn: TimeInterval = -3600) -> CalendarClass {
            CalendarClass(id: "x", classID: "c", label: "BIO 201", start: now, end: now.addingTimeInterval(endsIn), mark: mark, isCancelled: cancelled,
                          note: note)
        }
        let day = CrewCopy.weekday(now)
        XCTAssertEqual(CrewCopy.friendLine(item(.went, note: "Phone died"), name: "Sam", now: now), "\(day)’s BIO: “Phone died”")
        XCTAssertEqual(CrewCopy.friendLine(item(.off), name: "Sam", now: now), "Sam changed it: \(day)’s BIO was off")
        XCTAssertEqual(CrewCopy.friendLine(item(.off, endsIn: 3600), name: "Sam", now: now), "Sam changed it: \(day)’s BIO is off")
        XCTAssertEqual(CrewCopy.friendLine(item(.off, cancelled: true), name: "Sam", now: now), "\(day)’s BIO was cancelled")
        XCTAssertNil(CrewCopy.friendLine(item(.went), name: "Sam", now: now))
    }

    func testBoardRowsSayOneThingMore() {
        XCTAssertEqual(CrewCopy.boardRow(attended: 8, counted: 9, photos: 5, streak: 3, notInBet: false), "8 of 9, 5 photos")
        XCTAssertEqual(CrewCopy.boardRow(attended: 7, counted: 9, photos: 2, streak: 10, notInBet: false), "7 of 9, 10 streak")
        XCTAssertEqual(CrewCopy.boardRow(attended: 5, counted: 9, photos: 1, streak: 12, notInBet: true), "5 of 9, not in bet")
        XCTAssertEqual(CrewCopy.boardRow(attended: 6, counted: 9, photos: 0, streak: 0, notInBet: false), "6 of 9")
        XCTAssertEqual(CrewCopy.boardRow(attended: 6, counted: 9, photos: 1, streak: 0, notInBet: false), "6 of 9, 1 photo")
        XCTAssertEqual(CrewCopy.boardRow(attended: 0, counted: 0, photos: 0, streak: 0, notInBet: false), "No classes yet")
    }

    func testAgo() {
        func ago(_ seconds: TimeInterval, _ style: CrewCopy.AgoStyle) -> String {
            CrewCopy.ago(now.addingTimeInterval(-seconds), now: now, style: style)
        }
        XCTAssertEqual(ago(20, .long), "just now")
        XCTAssertEqual(ago(20, .short), "now")
        XCTAssertEqual(ago(4 * 60, .long), "4 minutes ago")
        XCTAssertEqual(ago(4 * 60, .medium), "4 min ago")
        XCTAssertEqual(ago(3 * 60, .short), "3m")
        XCTAssertEqual(ago(3600, .long), "1 hour ago")
        XCTAssertEqual(ago(50 * 3600, .long), "2 days ago")
        XCTAssertEqual(ago(-60, .long), "just now", "a clock a little ahead")
    }

    func testTheWeekHeadline() {
        XCTAssertEqual(CrewCopy.week(went: 8, counted: 9, left: 3, showsLeft: false), "8 of 9 this week")
        XCTAssertEqual(CrewCopy.week(went: 7, counted: 7, left: 4, showsLeft: true), "7 of 7, 4 left")
        XCTAssertEqual(CrewCopy.week(went: 0, counted: 0, left: 5, showsLeft: false), "5 classes this week")
        XCTAssertEqual(CrewCopy.week(went: 0, counted: 0, left: 0, showsLeft: false), "No classes this week")
        XCTAssertEqual(CrewCopy.week(went: 0, counted: 0, left: 2, showsLeft: false, hasUnknown: true), "No classes counted yet")
        XCTAssertEqual(CrewCopy.month(went: 0, counted: 0, isThisMonth: false, name: "May", hasUnknown: true), "No classes counted in May")
    }

    func testCoursesOnceEach() {
        func item(_ label: String, classID: String = "c") -> CalendarClass {
            CalendarClass(id: UUID().uuidString, classID: classID, label: label, start: now, end: now, mark: .went)
        }
        XCTAssertEqual(CrewCopy.courses([item("BIO 201"), item("CHEM 110"), item("BIO 201"), item("ART 1", classID: "")]), "BIO, CHEM")
        XCTAssertEqual(CrewCopy.courses(["A", "B", "C", "D"].map { item($0) }, limit: 2), "A, B +2")
    }

    func testRecapWords() {
        func recap(_ winners: [String], hook: [String], mine: Int) -> Recap {
            Recap(period: .week, interval: DateInterval(start: now, duration: 7 * 86_400),
                  leaderboard: Scoring.rank([line("me", mine, 9), line("jo", 9, 9), line("oscar", 3, 9)]), winners: winners,
                  stake: hook.isEmpty ? nil : .init(text: "coffee", inTheBet: [], onTheHook: hook), isFinal: true)
        }
        let names = ["jo": "Jo", "oscar": "Oscar", "me": "Maya"]
        XCTAssertEqual(CrewCopy.recapTitle(recap(["jo"], hook: ["oscar"], mine: 8), names: names, me: "me"),
                       "Jo wins. Oscar’s on the hook")
        XCTAssertEqual(CrewCopy.recapTitle(recap(["me"], hook: [], mine: 8), names: names, me: "me"), "You win.")
        XCTAssertEqual(CrewCopy.recapTitle(recap(["me", "jo"], hook: ["me"], mine: 9), names: names, me: "me"),
                       "You and Jo win. You’re on the hook")
        // As the recap it opens: a tie puts the bet on everyone in it, and nobody wins a week nobody went.
        var tied = recap(["me", "jo"], hook: ["jo", "me"], mine: 9)
        tied.stake?.inTheBet = ["me", "jo"]
        XCTAssertEqual(CrewCopy.recapTitle(tied, names: names, me: "me"), "You and Jo win. 2 on the hook", "Oscar isn't in the bet")
        tied.leaderboard = Scoring.rank([line("me", 9, 9), line("jo", 9, 9)])
        XCTAssertEqual(CrewCopy.recapTitle(tied, names: names, me: "me"), "Everyone tied. You’re all on the hook")
        var nobody = recap(["jo"], hook: ["jo"], mine: 0)
        nobody.leaderboard = Scoring.rank([line("me", 0, 9), line("jo", 0, 9)])
        XCTAssertEqual(CrewCopy.recapTitle(nobody, names: names, me: "me"), "Nobody wins the week")
        XCTAssertEqual(CrewCopy.recapSub(recap(["jo"], hook: [], mine: 8), me: "me"), "You came 2nd · 89%")
        XCTAssertEqual([1, 2, 3, 4, 11, 12, 21, 22].map(CrewCopy.ordinal), ["1st", "2nd", "3rd", "4th", "11th", "12th", "21st", "22nd"])
    }
}

/// Which state the top of Home is in, and what this phone remembers as seen.
@MainActor
final class HomeTopTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let now = Date(timeIntervalSince1970: 1_768_298_400)

    private func crew(_ photos: [StoryPhoto], loaded: Bool = true) -> CrewLook {
        let group = FriendGroup(id: "a", name: "Lab Rats", memberIDs: ["me", "jo"], agreement: "")
        return CrewLook(id: "a", name: "Lab Rats", snapshot: loaded ? GroupSnapshot(group: group, members: [], summaries: []) : nil,
                        sessions: [], board: [], standing: nil, photos: photos, unseen: photos.count)
    }

    private func photo(_ member: String, hoursAgo: Double) throws -> StoryPhoto {
        let item = FeedItem(id: "photo:\(member)\(hoursAgo)", memberID: member, createdAt: now.addingTimeInterval(-hoursAgo * 3600),
                            kind: .photo(photoID: "\(member)\(hoursAgo)", sessionID: nil))
        return try XCTUnwrap(StoryPhoto(crewID: "a", item: item))
    }

    private func top(_ crews: [CrewLook], recap: RecapTurn.Card? = nil, seen: Set<String> = []) -> HomeTop {
        HomeTop.decide(crews: crews, photos: crews.flatMap(\.photos), recap: recap, seen: seen, me: "me", now: now, calendar: calendar)
    }

    func testTheRecapComesFirstThenUnseenThenCaughtUp() throws {
        let jo = try photo("jo", hoursAgo: 1), mine = try photo("me", hoursAgo: 2)
        let recap = Recap(period: .week, interval: DateInterval(start: now.addingTimeInterval(-8 * 86_400), duration: 7 * 86_400), leaderboard: [], winners: [], isFinal: true)
        guard case .recap(let card) = top([crew([jo])], recap: .init(crewID: "a", recap: recap)) else { return XCTFail("recap") }
        XCTAssertEqual(card.crewID, "a")
        var old = recap
        old.interval = DateInterval(start: now.addingTimeInterval(-10 * 86_400), duration: 7 * 86_400)
        guard case .unseen = top([crew([jo])], recap: .init(crewID: "a", recap: old)) else { return XCTFail("by Wednesday the new week counts") }
        guard case .unseen(let list) = top([crew([jo, mine])], recap: .init(crewID: "another Crew", recap: recap)) else { return XCTFail("unseen") }
        XCTAssertEqual(list, [jo], "my own photo is never new")
        guard case .caughtUp(let shown, let isToday) = top([crew([jo, mine])], seen: [jo.id]) else { return XCTFail("caught up") }
        XCTAssertEqual(shown, jo)
        XCTAssertTrue(isToday)
    }

    func testEmptyStates() {
        guard case .noCrew = top([]) else { return XCTFail("no Crew") }
        guard case .loading = top([crew([], loaded: false)]) else { return XCTFail("loading") }
        guard case .quiet = top([crew([])]) else { return XCTFail("quiet") }
        guard case .loading = top([crew([]), crew([], loaded: false)]) else { return XCTFail("one Crew is still on its way") }
    }

    func testSeenIsRememberedAndOldEntriesGo() throws {
        let suite = "SeenPhotosStoreTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SeenPhotosStore(defaults: defaults, now: now)
        store.mark("jo|1", now: now)
        store.mark("ria|2", now: now.addingTimeInterval(20 * 86_400))
        XCTAssertEqual(SeenPhotosStore(defaults: defaults, now: now.addingTimeInterval(20 * 86_400)).seen, ["jo|1", "ria|2"])
        XCTAssertEqual(SeenPhotosStore(defaults: defaults, now: now.addingTimeInterval(22 * 86_400)).seen, ["ria|2"])
        store.forgetAll()
        XCTAssertTrue(SeenPhotosStore(defaults: defaults, now: now).seen.isEmpty)
    }
}

/// The designed icons are drawn from their SVG data.
final class SVGIconTests: XCTestCase {
    private func box(_ icon: SVGIcon) -> CGRect { SVGPathData.path(icon.d).boundingRect }

    func testHouseAndBars() {
        XCTAssertEqual(box(.home), CGRect(x: 3, y: 4, width: 18, height: 16))
        XCTAssertEqual(box(.board), CGRect(x: 4, y: 6, width: 16, height: 14))
        XCTAssertEqual(box(.close), CGRect(x: 6, y: 6, width: 12, height: 12))
    }

    func testArcsMakeCirclesAndNumbersRunTogether() {
        let circle = SVGPathData.path("M12 4a4 4 0 1 1 0 8a4 4 0 1 1 0-8").boundingRect
        XCTAssertEqual(circle.minX, 8, accuracy: 0.05)
        XCTAssertEqual(circle.maxX, 16, accuracy: 0.05)
        XCTAssertEqual(circle.minY, 4, accuracy: 0.05)
        XCTAssertEqual(circle.maxY, 12, accuracy: 0.05)
        // The sun is the upper half: sweep decides the side.
        let sun = SVGPathData.path("M7 18a5 5 0 0 1 10 0").boundingRect
        XCTAssertEqual(sun.minY, 13, accuracy: 0.05)
        XCTAssertEqual(sun.maxY, 18, accuracy: 0.05)
        XCTAssertEqual(SVGPathData.path("M1.5.5l-1-.5").currentPoint, CGPoint(x: 0.5, y: 0))
    }

    func testEveryIconStaysInItsBox() {
        for icon in [SVGIcon.home, .stories, .board, .me, .camera, .settings, .star, .sunrise, .comeback, .trendUp, .lock] {
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 24, height: 24).contains(box(icon)), icon.d)
        }
    }
}
