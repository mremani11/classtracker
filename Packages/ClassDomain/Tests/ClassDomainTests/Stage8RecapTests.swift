import XCTest
@testable import ClassDomain

/// Stage 8: the weekly reel, the winner card and the weekly page.
final class Stage8RecapTests: XCTestCase {
    // Week of Mon 14 Dec 2026 (New York).
    let week = DateInterval(start: at(2026, 12, 14), end: at(2026, 12, 21))
    let crew = ["jo", "sam", "me"]
    let names = ["jo": "Jo", "sam": "Sam", "me": "Maya"]

    /// A class at 10:00, `day` days after `monday`, with a known id.
    private func cls(_ member: String, _ day: Int, _ went: Bool = true, classID: String = "bio", from monday: Date? = nil) -> SessionSummary {
        var s = session((monday ?? week.start).adding(hours: 24 * Double(day) + 10), present: went ? 50 : 0,
                        status: went ? .verified : .missed, member: member, classID: classID)
        s.id = "\(classID)-\(member)-\(Int(s.scheduledStart.timeIntervalSince1970))"
        return s
    }

    private func post(_ id: String, _ member: String, _ day: Int, session: SessionSummary? = nil, caption: String? = nil,
                      hour: Double = 10) -> FeedItem {
        FeedItem(id: FeedItem.photoID(id), memberID: member, createdAt: week.start.adding(hours: 24 * Double(day) + hour),
                 kind: .photo(photoID: id, sessionID: session?.id, caption: caption))
    }

    private func react(_ item: FeedItem, _ who: String, _ emoji: String = "🔥") -> Reaction {
        Reaction(itemID: item.id, memberID: who, emoji: emoji, createdAt: item.createdAt.adding(minutes: 5))
    }

    private func recap(_ sessions: [SessionSummary], posts: [FeedItem] = [], reactions: [Reaction] = [],
                       text: String = "", bet: [String] = [], members: [String]? = nil) -> Recap {
        Recaps.build(period: .week, interval: week, memberIDs: members ?? crew, sessions: sessions, posts: posts, reactions: reactions,
                     agreementText: text, inTheBet: bet,
                     improvement: (Badges.previousWeek(week, calendar: newYork), week), calendar: newYork, at: later)
    }

    private func page(_ recap: Recap, _ sessions: [SessionSummary], posts: [FeedItem] = [], reactions: [Reaction] = [],
                      season: Season? = nil) -> WeekPage? {
        WeekPages.page(from: recap, crewID: "g", crewName: "Lab Rats", names: names, sessions: sessions, posts: posts,
                       reactions: reactions, comments: [], season: season, calendar: newYork)
    }

    // MARK: Reel

    func testTheBestPhotoOfEachDayMondayToFriday() {
        let monA = post("monA", "jo", 0, hour: 9), monB = post("monB", "sam", 0)
        let wedQuietLate = post("wed2", "jo", 2, hour: 12), wedQuiet = post("wed1", "me", 2)
        let sat = post("sat", "jo", 5)
        let clips = WeekReel.clips(week: week, posts: [sat, wedQuietLate, wedQuiet, monA, monB],
                                   reactions: [react(monB, "jo"), react(sat, "me")], comments: [], sessions: [],
                                   calendar: newYork, at: later)
        XCTAssertEqual(clips.map(\.id), ["photo:monB", "photo:wed1"],
                       "reactions decide, then the earlier one; no Tuesday, Saturday isn't in the reel")
        XCTAssertEqual(clips.map(\.day), [week.start, at(2026, 12, 16)])
        XCTAssertEqual(WeekReel.ranked(posts: [sat, monA, monB], reactions: [react(sat, "me")], comments: [], in: week).first?.id,
                       "photo:sat", "the photo of the week can be a weekend one")
    }

    func testALateFridayPhotoIsStillFridays() {

        let w = Scoring.weekInterval(containing: at(2026, 3, 11), calendar: newYork)
        let friday = FeedItem(id: "photo:f", memberID: "jo", createdAt: at(2026, 3, 13, 23, 50), kind: .photo(photoID: "f", sessionID: nil))
        let clips = WeekReel.clips(week: w, posts: [friday], reactions: [], comments: [], sessions: [], calendar: newYork, at: later)
        XCTAssertEqual(clips.map(\.day), [at(2026, 3, 13)])
    }

    func testWhatIsSaidAboutAPhoto() {
        let mon = cls("me", 0), tue = cls("me", 1, false), thu = cls("me", 3)
        let run = (0..<5).map { cls("jo", $0) }
        let all = [mon, tue, thu] + run
        func fact(_ p: FeedItem) -> WeekReel.Fact { WeekReel.fact(for: p, sessions: all, at: later) }
        XCTAssertEqual(fact(post("a", "me", 3, session: thu, caption: "made it")), .caption("made it"))
        XCTAssertEqual(fact(post("a", "me", 3, session: thu)), .comeback(missedOn: tue.scheduledStart))
        XCTAssertEqual(fact(post("a", "me", 0, session: mon)), .plain)
        XCTAssertEqual(fact(post("a", "jo", 3, session: run[3])), .plain, "four isn't worth saying")
        XCTAssertEqual(fact(post("a", "jo", 4, session: run[4])), .streak(5))
        XCTAssertEqual(fact(post("a", "jo", 4)), .plain, "a photo without a class")
    }

    func testMadeEveryoneLaugh() {
        let p = post("a", "me", 0)
        XCTAssertFalse(WeekReel.madeEveryoneLaugh(p, reactions: [react(p, "me", "😂"), react(p, "jo", "😂"), react(p, "sam")]))
        XCTAssertTrue(WeekReel.madeEveryoneLaugh(p, reactions: [react(p, "jo", "😂"), react(p, "sam", "💀")]))
    }

    func testStandingIsInClassesOrPlaces() {
        let sessions = [cls("jo", 0), cls("jo", 1), cls("jo", 2), cls("sam", 0), cls("sam", 1), cls("me", 0), cls("me", 1, false)]
        var board = recap(sessions).leaderboard
        XCTAssertEqual(WeekReel.standing(of: "jo", in: board), .won)
        XCTAssertEqual(WeekReel.standing(of: "sam", in: board), .place(2), "same %, fewer hours")
        XCTAssertEqual(WeekReel.standing(of: "me", in: board), .behind(1))
        XCTAssertEqual(WeekReel.standing(of: "gone", in: board), .noClasses)
        XCTAssertEqual(WeekReel.standing(of: nil, in: board), .noClasses)
        board = recap([cls("jo", 0)]).leaderboard
        XCTAssertEqual(WeekReel.standing(of: "me", in: board), .noClasses)
    }

    // MARK: Page

    func testAPageHasEverythingInIt() throws {
        let before = week.start.adding(hours: -7 * 24)
        // Jo: all three. Sam: missed Monday, back on Wednesday. Maya: missed two.
        let sessions = [cls("jo", 0), cls("jo", 2), cls("jo", 4), cls("sam", 0, false), cls("sam", 2), cls("sam", 4),
                        cls("me", 0), cls("me", 2, false), cls("me", 4, false), cls("jo", 0, from: before)]
        let photo = post("p", "sam", 2, session: sessions[4], caption: "front row for once")
        let r = recap(sessions, posts: [photo], text: "buys everyone coffee", bet: ["jo", "me"])
        let p = try XCTUnwrap(page(r, sessions, posts: [photo]))
        XCTAssertEqual(p.weekID, "2026-12-14")
        XCTAssertEqual(p.weekNumber, 2)
        XCTAssertEqual(p.id, "g|2026-12-14")
        XCTAssertEqual(p.winners, [.init(memberID: "jo", name: "Jo", attended: 3, counted: 3)])
        XCTAssertEqual(p.awards, [WeekAward(memberID: "sam", name: "Sam", kind: .bestComeback, count: 1),
                                  WeekAward(memberID: "jo", name: "Jo", kind: .longestStreak, count: 4),
                                  WeekAward(memberID: "me", name: "Maya", kind: .mysteriousAbsence, count: 2)])
        XCTAssertEqual(p.photo, .init(photoID: "p", memberID: "sam", name: "Sam", caption: "front row for once",
                                      classLabel: "BIO", takenAt: photo.createdAt))
        XCTAssertEqual(p.stake, .init(text: "buys everyone coffee",
                                      losers: [.init(memberID: "me", name: "Maya", attended: 1, counted: 3)]))
        XCTAssertEqual(try JSONDecoder().decode(WeekPage.self, from: JSONEncoder().encode(p)), p)
    }

    func testNoPageForAnEmptyWeekOrAnotherPeriod() {
        XCTAssertNil(page(recap([]), []))
        var month = recap([cls("jo", 0)])
        month.period = .month
        XCTAssertNil(page(month, []))
    }

    func testAwardsGoRoundAndTheTeasingOneIsRare() {
        // Everyone missed one: nobody stands out, and one miss isn't an absence.
        XCTAssertEqual(WeekPages.awards(recap([cls("jo", 0), cls("jo", 1, false), cls("sam", 0), cls("sam", 1, false)]), posts: []).map(\.kind), [])
        // Two miss the same number: not teased.
        let shared = recap([cls("jo", 0), cls("sam", 0, false), cls("sam", 1, false), cls("me", 0, false), cls("me", 1, false)])
        XCTAssertFalse(WeekPages.awards(shared, posts: []).contains { $0.kind == .mysteriousAbsence })
        // Jo has the streak already, so Jo's photos don't also win; Sam's fewer photos don't either.
        let streak = recap([cls("jo", 0), cls("jo", 1), cls("sam", 0)])
        let posts = [post("a", "jo", 0), post("b", "jo", 1), post("c", "sam", 0)]
        XCTAssertEqual(WeekPages.awards(streak, posts: posts).map(\.kind), [.longestStreak])
        XCTAssertEqual(WeekPages.awards(recap([cls("jo", 0), cls("sam", 0)]), posts: posts).map(\.kind), [.mostPhotos])
    }

    func testTheWinnerIsNeverTheAbsentOne() {
        // The only one with classes, and missed all of them.
        let r = recap([cls("jo", 0, false), cls("jo", 1, false)])
        XCTAssertEqual(r.winners, ["jo"])
        XCTAssertTrue(WeekPages.awards(r, posts: []).isEmpty)
    }

    func testWeekNumbers() {
        func number(_ sessions: [SessionSummary], _ season: Season? = nil) -> Int {
            WeekPages.weekNumber(of: week, season: season, sessions: sessions, calendar: newYork)
        }
        func weeksAgo(_ n: Double) -> SessionSummary { cls("jo", 1, from: week.start.adding(hours: -n * 7 * 24)) }
        XCTAssertEqual(number([]), 1)
        XCTAssertEqual(number([weeksAgo(1), weeksAgo(4)]), 5, "two weeks off is no break")
        XCTAssertEqual(number([weeksAgo(1), weeksAgo(5)]), 2, "three weeks without a class: a new semester")
        // Across the clock change in November.
        XCTAssertEqual(number((1...10).map { weeksAgo(Double($0)) }), 11)
        let season = Season(id: "s", name: "Fall", start: at(2026, 9, 9), end: at(2026, 12, 20))
        XCTAssertEqual(number([], season), 15, "the season starts in the week of 7 September")
        let next = Season(id: "s", name: "Spring", start: at(2027, 1, 4), end: at(2027, 5, 1))
        XCTAssertEqual(number([], next), 1, "a season the week isn't in doesn't count")
    }
}

final class BetWordingTests: XCTestCase {
    func testFinishingTheLine() {
        XCTAssertTrue(BetWording.finishesTheLine("  buys everyone coffee"))
        XCTAssertFalse(BetWording.finishesTheLine("Lowest weekly % buys the group coffee"))
        XCTAssertFalse(BetWording.finishesTheLine("2 coffees"))
        XCTAssertFalse(BetWording.finishesTheLine(" "))
        XCTAssertEqual(BetWording.ending(" does the dishes for a week\n"), "does the dishes for a week")
        XCTAssertNil(BetWording.ending("Loser pays"))
        XCTAssertNil(BetWording.ending("sings\nand dances"))
        XCTAssertNil(BetWording.ending(String(repeating: "a", count: 61)))
    }
}

final class PhotoPlacementTests: XCTestCase {
    func testAPositionIsAFractionOfThePhotoNotTheScreen() {
        // A 3:4 photo in a tall screen: full height, cut on the left and right.
        let fill = PhotoPlacement(photo: CGSize(width: 900, height: 1200), in: CGSize(width: 402, height: 874))
        XCTAssertEqual(fill.frame.height, 874, accuracy: 0.001)
        XCTAssertEqual(fill.frame.width, 655.5, accuracy: 0.001)
        XCTAssertEqual(fill.frame.midX, 201, accuracy: 0.001)
        let drawn = CGPoint(x: 312, y: 466)
        let position = fill.position(drawn)
        XCTAssertEqual(position.x, 0.669, accuracy: 0.001)
        let back = fill.point(position)
        XCTAssertEqual(back.x, 312, accuracy: 0.5)
        XCTAssertEqual(back.y, 466, accuracy: 0.5)
        // The same spot of the photo in a square.
        let square = PhotoPlacement(photo: CGSize(width: 900, height: 1200), in: CGSize(width: 300, height: 300))
        XCTAssertEqual(square.frame, CGRect(x: 0, y: -50, width: 300, height: 400))
        XCTAssertEqual(square.point(BadgePosition(x: 0.5, y: 0.5)), CGPoint(x: 150, y: 150))
    }

    func testUnknownSizesAndEdges() {
        let view = CGSize(width: 300, height: 400)
        XCTAssertEqual(PhotoPlacement(photo: nil, in: view).frame, CGRect(x: 0, y: 0, width: 300, height: 400))
        XCTAssertEqual(PhotoPlacement(photo: .zero, in: view).frame, CGRect(x: 0, y: 0, width: 300, height: 400))
        let fill = PhotoPlacement(photo: nil, in: view)
        XCTAssertEqual(fill.keepingInside(CGPoint(x: -20, y: 390), size: 100), CGPoint(x: 50, y: 350))
        XCTAssertEqual(PhotoPlacement(photo: nil, in: .zero).position(.zero), .defaultCorner)
    }
}
