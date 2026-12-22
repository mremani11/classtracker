import XCTest
@testable import ClassDomain

/// Stage 8, fix round 1: which bet is on my paper, what counts as a signature, when the recap opens,
/// and which saved page may be replaced.
final class Stage8FixTests: XCTestCase {
    // MARK: The bet on my paper

    private let monday = at(2026, 12, 21)
    private let thursday = at(2026, 12, 17)

    private func settings(_ now: String, coming: String? = nil) -> GroupSettings {
        let change = coming.map {
            SettingProposal(id: "p", proposerID: "jo", createdAt: thursday, change: .agreement(text: $0), acceptedBy: ["jo"],
                            outcome: .agreed, closedAt: thursday, effectiveFrom: monday)
        }
        let season = SettingProposal(id: "s", proposerID: "jo", createdAt: thursday, change: .season(nil), acceptedBy: ["jo"],
                                     outcome: .agreed, closedAt: thursday, effectiveFrom: monday)
        return GroupSettings(agreement: Agreement(text: now), season: nil, upcoming: [change, season].compactMap { $0 })
    }

    private func signature(from: Date) -> AgreementSignature {
        AgreementSignature(memberID: "me", signedAt: from, effectiveFrom: from)
    }

    func testANewSignerSeesTheBetThatWillApplyToThem() throws {
        let both = settings("buys coffee", coming: "sings karaoke")
        let mine = try XCTUnwrap(Bet.paper(for: nil, settings: both, at: thursday))
        XCTAssertEqual(mine.text, "sings karaoke")
        XCTAssertEqual(mine.text, Bet.textToSign(both))
        XCTAssertTrue(mine.isComing)
        XCTAssertEqual(mine.otherText, "buys coffee", "what still runs until then")
        XCTAssertEqual(mine.changesOn, monday)
        // I signed this week: my signature is for karaoke as well, so it's never shown on coffee.
        XCTAssertEqual(Bet.paper(for: signature(from: monday), settings: both, at: thursday), mine)
    }

    func testWhoIsInTheRunningBetSeesThatOne() {
        let paper = Bet.paper(for: signature(from: at(2026, 12, 7)), settings: settings("buys coffee", coming: "sings karaoke"), at: thursday)
        XCTAssertEqual(paper, Bet.Paper(text: "buys coffee", isComing: false, otherText: "sings karaoke", changesOn: monday))
    }

    func testOneBetOrNone() {
        XCTAssertNil(Bet.paper(for: nil, settings: settings(""), at: thursday))
        XCTAssertNil(Bet.textToSign(settings("")))
        XCTAssertEqual(Bet.paper(for: nil, settings: settings("buys coffee"), at: thursday),
                       Bet.Paper(text: "buys coffee", isComing: false, otherText: nil, changesOn: nil))
        for signed in [nil, signature(from: at(2026, 12, 7))] {
            XCTAssertEqual(Bet.paper(for: signed, settings: settings("", coming: "sings"), at: thursday),
                           Bet.Paper(text: "sings", isComing: true, otherText: nil, changesOn: monday))
        }
    }

    // MARK: Ink

    private let line: [[SignatureStrokes.Point]] = [(0...10).map { .init(x: 0.1 + Double($0) * 0.03, y: 0.5) }]

    func testATapIsntASignature() {
        XCTAssertFalse(SignatureStrokes.isSignature([]))
        XCTAssertFalse(SignatureStrokes.isSignature([[.init(x: 0.5, y: 0.5)]]))
        XCTAssertFalse(SignatureStrokes.isSignature([[.init(x: 0.5, y: 0.5)], [.init(x: 0.9, y: 0.2)]]), "two taps far apart")
        XCTAssertFalse(SignatureStrokes.isSignature([[.init(x: 0.5, y: 0.5), .init(x: 0.51, y: 0.52)]]), "a smudge")
        XCTAssertTrue(SignatureStrokes.isSignature(line))
        XCTAssertTrue(SignatureStrokes.isSignature([[.init(x: 0.5, y: 0.1), .init(x: 0.5, y: 0.9)]]), "a tall I")
    }

    func testInkBelongsToTheTextItWasDrawnOn() {
        var ink = BetInk()
        XCTAssertFalse(ink.put(on: "buys coffee", crewID: "g"), "opening the screen changes nothing")
        XCTAssertFalse(ink.isReady)
        ink.strokes = line
        XCTAssertTrue(ink.isReady)
        XCTAssertFalse(ink.put(on: "buys coffee", crewID: "g"))
        XCTAssertEqual(ink.strokes, line, "the same bet: kept")
        XCTAssertTrue(ink.put(on: "sings karaoke", crewID: "g"), "say so")
        XCTAssertTrue(ink.isEmpty)
        XCTAssertEqual(ink.text, "sings karaoke")

        ink.usesName = true
        XCTAssertTrue(ink.isReady)
        XCTAssertFalse(ink.put(on: "sings karaoke", crewID: "other"), "I switched Crews myself")
        XCTAssertTrue(ink.isEmpty, "but the same words in another Crew are another paper")
        ink.usesName = true
        XCTAssertFalse(ink.put(on: nil, crewID: "other"))
        XCTAssertTrue(ink.isEmpty)
    }

    // MARK: When the recap opens

    func testTheRecapWaitsForNewsAfterTheCache() {
        var s = RecapSettling()
        let t = thursday
        XCTAssertEqual(s.wait(crewID: "g", version: 1, at: t), RecapSettling.quiet, "the first answer can be Friday's")
        // The server's answers come in one by one: each one starts the quiet time again.
        XCTAssertEqual(s.wait(crewID: "g", version: 1, at: t.addingTimeInterval(1))!, RecapSettling.quiet - 1, accuracy: 0.001)
        XCTAssertEqual(s.wait(crewID: "g", version: 2, at: t.addingTimeInterval(2)), RecapSettling.quiet)
        XCTAssertNil(s.wait(crewID: "g", version: 2, at: t.addingTimeInterval(2 + RecapSettling.quiet)), "nothing newer: open")
        XCTAssertNil(s.wait(crewID: "g", version: 3, at: t.addingTimeInterval(60)), "it stays ready")
        // Another Crew, or back from the background: wait again.
        XCTAssertEqual(s.wait(crewID: "h", version: 4, at: t.addingTimeInterval(61)), RecapSettling.quiet)
        s.restart()
        XCTAssertEqual(s.wait(crewID: "h", version: 4, at: t.addingTimeInterval(100)), RecapSettling.quiet)
    }

    func testTheRecapDoesntWaitForever() {
        var s = RecapSettling()
        var t = thursday, version = 0, waited: TimeInterval = 0
        while let more = s.wait(crewID: "g", version: version, at: t) {
            XCTAssertGreaterThan(more, 0)
            t += 1; waited += 1; version += 1
            if waited > 60 { return XCTFail("never opens") }
        }
        XCTAssertEqual(waited, RecapSettling.longest, accuracy: 1)
    }

    // MARK: Saved pages

    private func page(_ winners: [String] = ["jo"], photo: String? = "p", stake: Bool = true) -> WeekPage {
        func person(_ id: String) -> WeekPage.Person { .init(memberID: id, name: id, attended: 3, counted: 3) }
        return WeekPage(crewID: "g", crewName: "G", weekID: "2026-12-14", weekStart: at(2026, 12, 14), weekEnd: monday, weekNumber: 3,
                        winners: winners.map(person), awards: [WeekAward(memberID: "ria", name: "Ria", kind: .bestComeback, count: 1)],
                        photo: photo.map { .init(photoID: $0, memberID: "sam", name: "Sam", caption: nil, classLabel: nil, takenAt: thursday) },
                        stake: stake ? .init(text: "buys coffee", losers: [person("leo")]) : nil)
    }

    func testAGoodPageIsntReplacedByAWorseOne() {
        let crew = ["jo", "sam", "ria", "leo", "me"]
        func may(_ saved: WeekPage?, by new: WeekPage, crew: [String] = crew, hasPosts: Bool = true) -> Bool {
            WeekPages.mayReplace(saved, with: new, memberIDs: crew, hasPosts: hasPosts)
        }
        XCTAssertTrue(may(nil, by: page(), hasPosts: false), "the first one is always saved")
        XCTAssertTrue(may(page(), by: page(["me"])), "a late change")
        // The winner, the photographer, someone with an award or who has to pay left the Crew.
        for gone in ["jo", "sam", "ria", "leo"] {
            XCTAssertFalse(may(page(), by: page(["me"]), crew: crew.filter { $0 != gone }), gone)
        }
        XCTAssertTrue(may(page(), by: page(["me"]), crew: crew.filter { $0 != "me" }), "someone the page doesn't name")
        // The feed didn't load.
        XCTAssertFalse(may(page(), by: page(photo: nil), hasPosts: false))
        XCTAssertTrue(may(page(photo: nil), by: page(["me"], photo: nil), hasPosts: false), "there was no photo to lose")
        // The bet didn't load.
        XCTAssertFalse(may(page(), by: page(stake: false)))
        XCTAssertTrue(may(page(stake: false), by: page()))
    }

    func testWhoPaysIsntLostWhenTheSignaturesDontLoad() {
        var nobody = page()
        nobody.stake = .init(text: "buys coffee", losers: [])
        let crew = ["jo", "sam", "ria", "leo"]
        XCTAssertFalse(WeekPages.mayReplace(page(), with: nobody, memberIDs: crew, hasPosts: true))
        XCTAssertTrue(WeekPages.mayReplace(nobody, with: page(), memberIDs: crew, hasPosts: true))
    }

    /// Leo left on Saturday. The phone still has Thursday's data, with Leo, for its first second: a page
    /// saved from that could never be replaced. So saving waits for the same quiet moment as opening.
    func testAPageIsntMadeFromOldDataWithSomeoneWhoLeftSince() {
        let news: [(at: TimeInterval, page: WeekPage, crew: [String])] = [
            (0, page(["ria"]), ["jo", "sam", "ria", "leo"]),
            (1, page(["jo"], stake: false), ["jo", "sam", "ria"]),
            (1 + RecapSettling.quiet, page(["jo"], stake: false), ["jo", "sam", "ria"]),   // looks again, nothing new
        ]
        var settling = RecapSettling(), saved: WeekPage?
        for (i, n) in news.enumerated() {
            guard settling.wait(crewID: "g", version: min(i, 1), at: thursday.addingTimeInterval(n.at)) == nil else { continue }
            if WeekPages.mayReplace(saved, with: n.page, memberIDs: n.crew, hasPosts: true) { saved = n.page }
        }
        XCTAssertEqual(saved?.winners.map(\.memberID), ["jo"])
    }

    func testUnknownAwardsAreSkipped() throws {
        let saved = page()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        let known = try XCTUnwrap(json["awards"] as? [[String: Any]])
        json["awards"] = [["memberID": "jo", "name": "Jo", "kind": "loudestYawn", "count": 2]] + known + ["nonsense"]
        let back = try JSONDecoder().decode(WeekPage.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back, saved)
    }

    func testThePhotoOfTheWeekKeepsItsBadge() throws {
        var saved = page()
        saved.photo?.badge = .earlyBird
        saved.photo?.badgePosition = BadgePosition(x: 0.3, y: 0.4)
        XCTAssertEqual(try JSONDecoder().decode(WeekPage.self, from: JSONEncoder().encode(saved)), saved)
        // Pages from before badges, and a badge this build doesn't know.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        var photo = try XCTUnwrap(json["photo"] as? [String: Any])
        photo["badge"] = "moonwalker"
        photo["badgePosition"] = nil
        json["photo"] = photo
        let back = try JSONDecoder().decode(WeekPage.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back, page())
    }

    func testAPageFromARecap() throws {
        let week = DateInterval(start: at(2026, 12, 14), end: monday)
        func cls(_ who: String, _ went: Bool) -> SessionSummary {
            session(week.start.adding(hours: 10), present: went ? 50 : 0, status: went ? .verified : .missed, member: who)
        }
        let post = FeedItem(id: "photo:p", memberID: "jo", createdAt: week.start.adding(hours: 10), kind: .photo(photoID: "p", sessionID: nil),
                            badge: .comeback, badgePosition: BadgePosition(x: 0.1, y: 0.2))
        func page(_ sessions: [SessionSummary]) throws -> (Recap, WeekPage) {
            let recap = Recaps.build(period: .week, interval: week, memberIDs: ["jo", "sam"], sessions: sessions, posts: [post],
                                     calendar: newYork, at: later)
            return (recap, try XCTUnwrap(WeekPages.page(from: recap, crewID: "g", crewName: "G", names: [:], sessions: sessions,
                                                         posts: [post], reactions: [], comments: [], calendar: newYork)))
        }
        let (won, winnerPage) = try page([cls("jo", true), cls("sam", false)])
        XCTAssertEqual(won.crowned, ["jo"])
        XCTAssertEqual(winnerPage.winners.map(\.memberID), ["jo"])
        XCTAssertEqual(winnerPage.photo?.badge, .comeback)
        XCTAssertEqual(winnerPage.photo?.badgePosition, BadgePosition(x: 0.1, y: 0.2))
        // Everybody slept in: rank 1 with nothing isn't a win.
        let (nobody, emptyPage) = try page([cls("jo", false), cls("sam", false)])
        XCTAssertFalse(nobody.winners.isEmpty, "the scoring rule itself doesn't change")
        XCTAssertEqual(nobody.crowned, [])
        XCTAssertEqual(emptyPage.winners, [])
    }

    // MARK: A badge on a photo

    func testABadgeStaysClearOfWhatsBelowAndOfTheSelfie() {
        let fill = PhotoPlacement(photo: nil, in: CGSize(width: 300, height: 400))
        XCTAssertEqual(fill.keepingInside(CGPoint(x: 150, y: 390), size: 100, bottom: 120), CGPoint(x: 150, y: 230))
        XCTAssertEqual(fill.keepingInside(CGPoint(x: 150, y: 100), size: 100, bottom: 120), CGPoint(x: 150, y: 100))
        XCTAssertEqual(fill.keepingInside(CGPoint(x: 150, y: 390), size: 100, bottom: 350), CGPoint(x: 150, y: 25), "no room: the middle of what's left")
        let selfie = CGRect(x: 208, y: 50, width: 76, height: 100)
        XCTAssertEqual(fill.keepingInside(CGPoint(x: 246, y: 80), size: 100, clearOf: selfie), CGPoint(x: 246, y: 200), "just below it")
        XCTAssertEqual(fill.keepingInside(CGPoint(x: 80, y: 80), size: 100, clearOf: selfie), CGPoint(x: 80, y: 80))
        // The names and the ✕ are over the top of the photo.
        XCTAssertEqual(fill.keepingInside(CGPoint(x: 150, y: 20), size: 100, top: 90), CGPoint(x: 150, y: 140))
        XCTAssertEqual(fill.keepingInside(CGPoint(x: 150, y: 200), size: 100, top: 90), CGPoint(x: 150, y: 200))
        XCTAssertEqual(fill.keepingInside(CGPoint(x: 246, y: 20), size: 100, top: 90, clearOf: selfie), CGPoint(x: 246, y: 200))
        XCTAssertEqual(fill.keepingInside(CGPoint(x: 150, y: 20), size: 100, top: 200, bottom: 140), CGPoint(x: 150, y: 230), "no room: the middle")
    }
}
