import XCTest
import SwiftUI
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

/// The mockups' Crew in a finished week (Mon 14 Dec 2026): Jo made all 9, I (Maya) was one behind,
/// Oscar went least.
enum LabRats {
    static let calendar = Calendar.current
    static let monday = Scoring.weekInterval(containing: calendar.date(from: DateComponents(year: 2026, month: 12, day: 16))!,
                                             calendar: calendar).start
    static let now = calendar.date(byAdding: .day, value: 8, to: monday)!
    static let names = ["me": "Maya", "jo": "Jo", "sam": "Sam", "ria": "Ria", "oscar": "Oscar", "leo": "Leo"]
    static let order = ["me", "jo", "sam", "ria", "oscar", "leo"]

    static func day(_ n: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: calendar.date(byAdding: .day, value: n, to: monday)!)!
    }

    static func cls(_ who: String, _ n: Int, _ label: String, _ went: Bool, hour: Int = 10) -> SessionSummary {
        SessionSummary(id: "\(label)-\(who)-\(n)", memberID: who, classID: label, classLabel: label, scheduledStart: day(n, hour),
                       scheduledEnd: day(n, hour, 50), minutesPresent: went ? 50 : 0, status: went ? .verified : .missed)
    }

    static func photo(_ who: String, _ n: Int, _ label: String, caption: String? = nil) -> FeedItem {
        FeedItem(id: "photo:\(who)\(n)", memberID: who, createdAt: day(n, 10, 5),
                 kind: .photo(photoID: "\(who)\(n)", sessionID: "\(label)-\(who)-\(n)", caption: caption))
    }

    /// Mornings and afternoons Monday to Thursday and Friday morning, 9 each; `missed` counts from Monday.
    static func week(_ who: String, _ labels: (String, String), missed: Set<Int>) -> [SessionSummary] {
        (0..<9).map { i in cls(who, i / 2, i % 2 == 0 ? labels.0 : labels.1, !missed.contains(i), hour: i % 2 == 0 ? 10 : 14) }
    }

    static func snapshot(bet: String = "buys everyone coffee", posts: [FeedItem]? = nil) -> GroupSnapshot {
        let sessions = week("jo", ("CHEM 110", "BIO 201"), missed: []) + week("me", ("BIO 201", "ECON 101"), missed: [2])
            + week("sam", ("ECON 101", "STAT 100"), missed: [1, 5]) + week("ria", ("PSYC 100", "STAT 100"), missed: [3, 4])
            + week("leo", ("HIST 140", "BIO 201"), missed: [1, 3, 5]) + week("oscar", ("HIST 140", "CHEM 110"), missed: [0, 1, 2, 3, 7])
        let shown = posts ?? [photo("jo", 0, "CHEM 110", caption: "front row for once"), photo("ria", 1, "PSYC 100"),
                              photo("sam", 2, "ECON 101", caption: "snack break counts as studying"), photo("me", 3, "BIO 201"),
                              photo("oscar", 4, "HIST 140", caption: "made it. barely.")]
        let laughs = [("jo", "😂"), ("ria", "😂")].map { Reaction(itemID: "photo:sam2", memberID: $0.0, emoji: $0.1, createdAt: day(2, 12)) }
        let loves = ["sam", "ria", "me"].map { Reaction(itemID: "photo:jo0", memberID: $0, emoji: "🔥", createdAt: day(0, 12)) }
        let signed = ["jo", "sam", "ria", "oscar", "me"].map {
            AgreementSignature(memberID: $0, signedAt: day(-20, 9), effectiveFrom: day(-14, 0))
        }
        return GroupSnapshot(group: FriendGroup(id: "lab", name: "Lab Rats", memberIDs: order, agreement: bet),
                             members: order.map { Member(id: $0, displayName: names[$0]!) }, summaries: sessions,
                             posts: shown, reactions: laughs + loves, signatures: signed)
    }

    /// A badge in the default corner, where the selfie is.
    static var cornerBadge: FeedItem {
        var item = photo("jo", 0, "CHEM 110", caption: "front row for once")
        item.badge = .earlyBird
        return item
    }

    static func colour(_ colour: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 76, height: 100)).image { context in
            colour.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 76, height: 100))
        }
    }

    static func story(_ snapshot: GroupSnapshot = snapshot(), me: String? = "me") -> RecapStory {
        let recap = snapshot.recap(.week, containing: monday, at: now, calendar: calendar)!
        return RecapStory(recap: recap, snapshot: snapshot, me: me, now: now, calendar: calendar)
    }
}

/// What the reel, the winner card, the page, the bet and the badges say.
final class Stage8CopyTests: XCTestCase {
    func testTheReelSaysWhoAndWhat() {
        let story = LabRats.story()
        XCTAssertEqual(story.clips.count, 5)
        XCTAssertEqual(ReelCopy.title(story.clips[0], in: story), "“front row for once”")
        XCTAssertEqual(ReelCopy.title(story.clips[1], in: story), "Made it to PSYC 100")
        XCTAssertEqual(ReelCopy.subtitle(story.clips[0], in: story), "Jo in CHEM 110")
        XCTAssertEqual(ReelCopy.subtitle(story.clips[1], in: story), "Ria")
        XCTAssertEqual(ReelCopy.subtitle(story.clips[2], in: story), "Sam in ECON 101, made everyone laugh")
        // Maya missed BIO 201 on Tuesday and was back on Wednesday; the photo is from Thursday.
        XCTAssertEqual(ReelCopy.title(story.clips[3], in: story), "Made it to BIO 201")
        let back = RecapStory(recap: story.recap, snapshot: LabRats.snapshot(posts: [LabRats.photo("me", 2, "BIO 201")]), me: "me",
                              now: LabRats.now, calendar: LabRats.calendar)
        XCTAssertEqual(ReelCopy.title(back.clips[0], in: back), "Back after missing \(LabRats.day(1, 10).formatted(.dateTime.weekday(.wide)))")
        XCTAssertEqual(ReelCopy.subtitle(back.clips[0], in: back), "You in BIO 201")
    }

    func testTheWinnerAndWhoTheBetIsOn() throws {
        let story = LabRats.story()
        XCTAssertEqual(ReelCopy.winner(story), "Jo wins the week")
        XCTAssertEqual(ReelCopy.winnerLine(story), "Never missed a class. You were one behind.")
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "Oscar buys everyone coffee")
        XCTAssertNil(ReelCopy.onTheHook(story)?.detail)

        XCTAssertEqual(ReelCopy.winner(LabRats.story(me: "jo")), "You win the week")
        XCTAssertEqual(ReelCopy.winnerLine(LabRats.story(me: "jo")), "Never missed a class.")
        let mine = try XCTUnwrap(ReelCopy.onTheHook(LabRats.story(me: "oscar")))
        XCTAssertEqual(mine.headline, "You’re on the hook")
        XCTAssertEqual(mine.detail, "buys everyone coffee")
        let sentence = try XCTUnwrap(ReelCopy.onTheHook(LabRats.story(LabRats.snapshot(bet: "Loser brings donuts"))))
        XCTAssertEqual(sentence.headline, "Oscar is on the hook")
        XCTAssertEqual(sentence.detail, "Loser brings donuts")
        XCTAssertNil(ReelCopy.onTheHook(LabRats.story(LabRats.snapshot(bet: ""))), "no bet, nobody on the hook")
    }

    func testSharedWeeksAndEmptyOnes() {
        var story = LabRats.story()
        story.recap.winners = ["jo", "me"]
        XCTAssertEqual(ReelCopy.winner(story), "You and Jo win the week")
        story.recap.winners = ["jo", "sam", "ria", "leo"]
        XCTAssertEqual(ReelCopy.winner(story), "Jo, Sam and 2 more win the week")
        story.recap.leaderboard = [LeaderboardEntry(rank: 1, score: ScoreLine(memberID: "jo", attendedCount: 0, countedCount: 3))]
        XCTAssertEqual(ReelCopy.winner(story), "Nobody wins the week")
        XCTAssertEqual(ReelCopy.word(3), "three")
        XCTAssertEqual(ReelCopy.word(14), "14")
        XCTAssertEqual(ReelCopy.place(2), "second")
        XCTAssertEqual(ReelCopy.place(12), "number 12")
    }

    func testEveryoneTied() throws {
        var story = LabRats.story()
        let everyone = LabRats.order
        story.recap.stake = .init(text: "buys everyone coffee", inTheBet: everyone, onTheHook: everyone)
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "Everyone tied, so you’re all on the hook")
        XCTAssertEqual(ReelCopy.onTheHook(story)?.detail, "buys everyone coffee")
        // Leo isn't in the bet.
        let five = everyone.filter { $0 != "leo" }
        story.recap.stake = .init(text: "buys everyone coffee", inTheBet: five, onTheHook: five.reversed())
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "Everyone in the bet tied, so it’s on all of them")
        story.recap.stake = .init(text: "buys everyone coffee", inTheBet: five, onTheHook: ["ria", "sam"])
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "Ria and Sam are on the hook")
    }

    func testTheRibbonNamesOrCountsEveryWinner() throws {
        var page = try XCTUnwrap(LabRats.story().page)
        func person(_ id: String, _ attended: Int = 9) -> WeekPage.Person {
            .init(memberID: id, name: LabRats.names[id]!, attended: attended, counted: 9)
        }
        page.winners = ["jo", "sam", "ria"].map { person($0) }
        XCTAssertEqual(ReelCopy.ribbon(page), "Jo, Sam and Ria won, 9 of 9")
        page.winners.append(person("leo"))
        XCTAssertEqual(ReelCopy.ribbon(page), "Jo, Sam and 2 more won, 9 of 9")
        page.winners = []
        XCTAssertEqual(ReelCopy.ribbon(page), "Nobody won")
        page.winners = [person("jo", 0)]
        XCTAssertEqual(ReelCopy.ribbon(page), "Nobody won")
    }

    /// Friday's data first, then the rest: until the winner is shown the story follows.
    func testTheStoryFollowsTheNewestData() throws {
        let monday = LabRats.photo("jo", 0, "CHEM 110"), wednesday = LabRats.photo("sam", 2, "ECON 101")
        let old = LabRats.story(LabRats.snapshot(posts: [monday, wednesday]))
        XCTAssertEqual(ReelCopy.winner(old), "Jo wins the week")
        // Jo's classes turn out to be missed, Ria posted on Tuesday, and Oscar's Wednesday photo beats Sam's.
        var later = LabRats.snapshot(posts: [monday, LabRats.photo("ria", 1, "PSYC 100"), wednesday, LabRats.photo("oscar", 2, "HIST 140")])
        later.reactions = [Reaction(itemID: "photo:oscar2", memberID: "me", emoji: "🔥", createdAt: LabRats.day(2, 12))]
        for i in later.summaries.indices where later.summaries[i].memberID == "jo" {
            later.summaries[i].status = .missed
            later.summaries[i].minutesPresent = 0
        }
        let new = LabRats.story(later)
        let (story, step) = old.following(new, step: 1)
        XCTAssertEqual(ReelCopy.winner(story), "You win the week")
        XCTAssertEqual(story.recap, new.recap)
        XCTAssertEqual(story.page, new.page, "the page I'll see is the one that's saved")
        XCTAssertEqual(story.clips.map(\.id), ["photo:jo0", "photo:ria1", "photo:sam2"], "the photo I'm looking at stays")
        XCTAssertEqual(step, 2)
        XCTAssertEqual(story.classLabels["photo:sam2"], "ECON 101")
        XCTAssertEqual(old.following(new, step: 0).step, 0)
        XCTAssertEqual(old.following(new, step: 0).story.clips.map(\.id), ["photo:jo0", "photo:ria1", "photo:oscar2"])

        // The feed didn't load: the photos stay, the winner still follows.
        later.posts = []
        let (kept, place) = old.following(LabRats.story(later), step: 1)
        XCTAssertEqual(kept.clips, old.clips)
        XCTAssertEqual(kept.page?.photo, old.page?.photo)
        XCTAssertEqual(place, 1)
        XCTAssertEqual(ReelCopy.winner(kept), "You win the week")
    }

    func testThePage() throws {
        let page = try XCTUnwrap(LabRats.story().page)
        XCTAssertEqual(ReelCopy.ribbon(page), "Jo won, 9 of 9")
        XCTAssertEqual(page.crewName, "Lab Rats")
        XCTAssertEqual(page.photo.map(ReelCopy.photoCaption), "“front row for once”")
        XCTAssertEqual(page.stake?.losers.map(\.name), ["Oscar"])
        XCTAssertFalse(page.awards.isEmpty)
        for kind in WeekAward.Kind.allCases {
            XCTAssertFalse(ReelCopy.award(WeekAward(memberID: "jo", name: "Jo", kind: kind, count: 10)).isEmpty)
        }
        XCTAssertEqual(ReelCopy.award(WeekAward(memberID: "r", name: "Ria", kind: .longestStreak, count: 10)), "Longest streak, 10 classes")
    }

    func testTheBetsWords() {
        XCTAssertEqual(BetCopy.smallPrint(crew: "Lab Rats", startsMonday: true),
                       "Lab Rats, starting Monday. Changing it takes everyone who signed.")
        XCTAssertNil(BetCopy.sittingOut([]))
        XCTAssertEqual(BetCopy.sittingOut(["Leo"]), "Leo is sitting this one out")
        XCTAssertEqual(BetCopy.sittingOut(["Leo", "Kim"]), "Leo and Kim are sitting this one out")
        XCTAssertTrue(BetCopy.ideas.dropLast().allSatisfy { BetWording.finishesTheLine($0.text) })
        let monday = LabRats.monday
        XCTAssertEqual(BetCopy.confirm("buys everyone coffee ", startingOn: monday),
                       "“Whoever goes to class least buys everyone coffee”\nA signature can’t be changed or taken back. "
                           + "You’re in the bet from \(AgreementCopy.day(monday)).")
        XCTAssertTrue(BetCopy.confirm("Loser pays", startingOn: monday).hasPrefix("“Loser pays”\n"))
        XCTAssertTrue(BetCopy.beforeSigning(startingOn: monday).contains(AgreementCopy.day(monday)), "from when")
        let first = BetCopy.cameFirst("Jo", bet: "sings", hadSigned: true)
        XCTAssertEqual(first.title, "Jo’s bet came first")
        XCTAssertTrue(first.text.contains("Whoever goes to class least sings") && first.text.contains("Your signature wasn’t used"))
        XCTAssertFalse(BetCopy.cameFirst("Jo", bet: "sings", hadSigned: false).text.contains("signature"))
        XCTAssertGreaterThan(BetCopy.size("short", largest: 50), BetCopy.size(String(repeating: "long ", count: 90), largest: 50))
    }

    func testTheBadgesWords() {
        let calendar = Calendar.current, now = Date()
        func row(_ times: Int, _ earned: Date) -> BadgeShelf.Earned {
            .init(kind: .comeback, times: times, latest: ClassDomain.Badge(kind: .comeback, classID: "", classLabel: "", earnedAt: earned, periodStart: earned))
        }
        let old = now.addingTimeInterval(-9 * 86_400)
        XCTAssertEqual(BadgeWords.note(row(1, now), now: now, calendar: calendar), "New today")
        XCTAssertEqual(BadgeWords.note(row(3, old), now: now, calendar: calendar), "3 times")
        XCTAssertEqual(BadgeWords.note(row(1, old), now: now, calendar: calendar), "Once")
        XCTAssertEqual(BadgeWords.next(.init(kind: .photoStreak, progress: .classes(done: 4, of: 10))), "Nearly there")
        XCTAssertEqual(BadgeWords.next(.init(kind: .photoStreak, progress: .classes(done: 0, of: 10))), "Next one")
        XCTAssertEqual(BadgeWords.count(15), "15×")
        XCTAssertNil(BadgeWords.count(1))
        XCTAssertNil(BadgeWords.count(0))
        XCTAssertEqual(BadgeWords.spoken(.perfectWeek, times: 15), "Perfect week, 15 times")
        XCTAssertEqual(BadgeWords.spoken(.perfectWeek, times: 1), "Perfect week")
        func again(_ kind: BadgeKind, _ times: Int) -> BadgeShelf.Again {
            .init(badge: ClassDomain.Badge(kind: kind, classID: "", classLabel: "", earnedAt: old, periodStart: old), times: times)
        }
        let one = BadgeWords.again([again(.perfectWeek, 15)])
        XCTAssertEqual([one.title, one.detail, one.spoken], ["Perfect week again", "That’s 15×", "Earned again: Perfect week, 15 times"])
        let two = BadgeWords.again([again(.perfectWeek, 15), again(.earlyBird, 9)])
        XCTAssertEqual([two.title, two.detail, two.spoken],
                       ["Earned again", "Perfect\u{00A0}week\u{00A0}15×, Early\u{00A0}bird\u{00A0}9×", "Earned again: Perfect week, 15 times. Early bird, 9 times"])
        XCTAssertEqual(BadgeWords.note(.init(kind: .comeback, times: 0, latest: nil), now: now, calendar: calendar), "Worn now",
                       "another Crew's, or it doesn't count any more: the phone can't tell")
        XCTAssertEqual(BadgeWords.goal(.init(kind: .photoStreak, progress: .classes(done: 4, of: 10)), now: now, calendar: calendar), "4 of 10 classes")
        XCTAssertEqual(BadgeWords.rarity(others: ["Jo"], crewSize: 6), "Only you and Jo have this one.")
        XCTAssertEqual(BadgeWords.rarity(others: [], crewSize: 6), "Only you have this one.")
        XCTAssertEqual(BadgeWords.rarity(others: ["Jo", "Sam", "Ria", "Leo"], crewSize: 6), "Jo, Sam and 2 more have it too.")
        XCTAssertNil(BadgeWords.rarity(others: [], crewSize: 1))
        for kind in BadgeKind.allCases {
            XCTAssertFalse(BadgeWords.toGet(kind).isEmpty)
            XCTAssertFalse(BadgeIcon.unit(kind).isEmpty)
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 24, height: 24).contains(BadgeIcon.unit(kind).boundingRect), "\(kind)")
        }
    }

    func testASignatureIsDrawnInItsBox() {
        let strokes = SignatureStrokes(strokes: [[.init(x: 0, y: 0), .init(x: 0.5, y: 1), .init(x: 1, y: 0.5)], [.init(x: 0.25, y: 0.25)]])
        let box = SignatureInk(strokes: strokes.strokes).path(in: CGRect(x: 10, y: 20, width: 298, height: 88)).boundingRect
        XCTAssertEqual(box.minX, 10, accuracy: 0.5)
        XCTAssertEqual(box.maxX, 308, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(box.minY, 19.5)
        XCTAssertLessThanOrEqual(box.maxY, 108.5)
    }
}

/// The weekly pages on disk, and which badges were seen.
@MainActor
final class Stage8StoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pages-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    func testAPageSurvivesARelaunchWithItsPhoto() throws {
        var page = try XCTUnwrap(LabRats.story().page)
        let store = WeekPageStore(directory: directory)
        store.save(page)
        XCTAssertTrue(store.needsPhoto(page))
        store.save(page, photo: Data([1, 2, 3]))
        let again = WeekPageStore(directory: directory)
        XCTAssertEqual(again.pages(crewID: "lab"), [page])
        XCTAssertEqual(again.photoData(for: page), Data([1, 2, 3]))
        XCTAssertFalse(again.needsPhoto(page))

        // A late change keeps the picture. So does another photo of the week, until its own is here.
        page.awards = []
        again.save(page)
        XCTAssertEqual(again.photoData(for: page), Data([1, 2, 3]))
        let before = page
        page.photo?.photoID = "other"
        page.weekNumber = 4
        again.save(page)
        XCTAssertNil(again.photoData(for: page), "never the old picture under the new photo's name")
        XCTAssertTrue(again.needsPhoto(page))
        let meanwhile = try XCTUnwrap(again.pages(crewID: "lab").first)
        XCTAssertEqual(meanwhile.weekNumber, 4, "the rest is up to date")
        XCTAssertEqual(meanwhile.photo, before.photo)
        XCTAssertEqual(again.photoData(for: meanwhile), Data([1, 2, 3]))
        again.save(page, photo: Data([4, 5]))
        XCTAssertEqual(again.photoData(for: page), Data([4, 5]))
        XCTAssertFalse(again.needsPhoto(page))
        XCTAssertEqual(again.pages(crewID: "lab"), [page])
        XCTAssertEqual(again.pages(crewID: "lab").count, 1, "the same week, replaced")

        // Weeks in order, Crews and fake data apart.
        var earlier = page
        earlier.weekID = "2026-12-07"
        again.save(earlier)
        XCTAssertEqual(again.pages(crewID: "lab").map(\.weekID), ["2026-12-07", page.weekID])
        XCTAssertEqual(again.pages(crewID: "other"), [])
        XCTAssertEqual(again.pages(crewID: "lab", fake: true), [])
        page.crewID = "../odd id"
        again.save(page, fake: true)
        XCTAssertEqual(again.pages(crewID: "../odd id", fake: true), [page])
    }

    func testAnUnreadableFileIsSkippedAndKept() throws {
        let page = try XCTUnwrap(LabRats.story().page)
        let store = WeekPageStore(directory: directory)
        store.save(page)
        let bad = directory.appendingPathComponent("live/lab/2026-01-05.json")
        try Data("nope".utf8).write(to: bad)
        XCTAssertEqual(store.pages(crewID: "lab"), [page])
        XCTAssertTrue(FileManager.default.fileExists(atPath: bad.path))
    }

    func testANewBadgeIsCelebratedOnce() {
        let defaults = UserDefaults(suiteName: "Stage8-\(UUID().uuidString)")!
        let now = Date()
        func badge(_ kind: BadgeKind, daysAgo: Double) -> ClassDomain.Badge {
            ClassDomain.Badge(kind: kind, classID: "", classLabel: "", earnedAt: now.addingTimeInterval(-daysAgo * 86_400),
                              periodStart: now.addingTimeInterval(-(daysAgo + 7) * 86_400))
        }
        let first = [badge(.comeback, daysAgo: 1), badge(.gettingBetter, daysAgo: 2)]
        let center = BadgeCenter(defaults: defaults)
        center.check(first, fake: false, now: now)
        XCTAssertEqual(center.showing.map(\.kind), [.comeback], "one on the first day, not everything ever earned")
        // Closed without being seen: it comes back.
        let relaunched = BadgeCenter(defaults: defaults)
        relaunched.check(first, fake: false, now: now)
        XCTAssertEqual(relaunched.showing.map(\.kind), [.comeback])
        relaunched.finish()
        XCTAssertTrue(relaunched.showing.isEmpty)
        relaunched.check(first + [badge(.fullMonth, daysAgo: 0)], fake: false, now: now)
        XCTAssertTrue(relaunched.showing.isEmpty, "one full screen each time the app is opened")
        relaunched.cameBack()
        relaunched.check(first, fake: false, now: now)
        XCTAssertTrue(relaunched.showing.isEmpty)
        relaunched.check(first + [badge(.fullMonth, daysAgo: 0)], fake: false, now: now)
        XCTAssertEqual(relaunched.showing.map(\.kind), [.fullMonth])
        relaunched.finish()
        relaunched.cameBack()
        relaunched.check(first, fake: true, now: now)
        XCTAssertEqual(relaunched.showing.count, 1, "fake badges are remembered apart")
    }

    func testAStreakThatAPhotoFinishesIsCelebratedAfterClass() {
        let start = Date(timeIntervalSince1970: 1_797_000_000), end = start.addingTimeInterval(3_000)
        for kind in [BadgeKind.tenStreak, .photoStreak] {
            let badge = ClassDomain.Badge(kind: kind, classID: "bio", classLabel: "BIO 201", earnedAt: end,
                                          periodStart: start.addingTimeInterval(-30 * 86_400))
            let center = BadgeCenter(defaults: UserDefaults(suiteName: "Stage8-\(UUID().uuidString)")!)
            for minutes in [10.0, 20] {
                center.check([badge], fake: false, now: start.addingTimeInterval(minutes * 60))
                XCTAssertTrue(center.showing.isEmpty && center.againCard.isEmpty, "\(kind) during class")
            }
            center.check([badge], fake: false, now: end.addingTimeInterval(60))
            XCTAssertEqual(center.showing, [badge])
            center.finish()
            center.cameBack()
            center.check([badge], fake: false, now: end.addingTimeInterval(120))
            XCTAssertTrue(center.showing.isEmpty, "once")
        }
    }

    func testABadgeEarnedAgainGetsTheSmallCard() {
        let defaults = UserDefaults(suiteName: "Stage8-\(UUID().uuidString)")!
        let now = Date()
        func week(_ kind: BadgeKind, _ weeksAgo: Double) -> ClassDomain.Badge {
            ClassDomain.Badge(kind: kind, classID: "", classLabel: "", earnedAt: now.addingTimeInterval(-weeksAgo * 7 * 86_400 - 60),
                              periodStart: now.addingTimeInterval(-(weeksAgo + 1) * 7 * 86_400 - 60))
        }
        let old = [week(.perfectWeek, 4), week(.perfectWeek, 3)]
        // Straight after the update: what came in the meantime is old news.
        defaults.set(old.map(\.id), forKey: BadgeCenter.key(fake: false))
        let center = BadgeCenter(defaults: defaults)
        center.check(old + [week(.perfectWeek, 1)], fake: false, now: now)
        XCTAssertTrue(center.showing.isEmpty && center.againCard.isEmpty)

        // The next one, together with a first one: the full screen, then the card.
        let new = old + [week(.perfectWeek, 1), week(.perfectWeek, 0), week(.comeback, 0)]
        center.check(new, fake: false, now: now)
        XCTAssertEqual(center.showing.map(\.kind), [.comeback])
        XCTAssertTrue(center.againCard.isEmpty, "not under the full screen")
        // The camera opens first: nothing has been seen, and all of it comes back.
        center.standAside()
        center.check(new, fake: false, now: now)
        center.finish()
        XCTAssertEqual(center.againCard.map(\.times), [4])
        center.againCameUp()
        center.standAside()
        XCTAssertTrue(center.againCard.isEmpty)
        center.cameBack()
        center.check(new, fake: false, now: now)
        XCTAssertTrue(center.showing.isEmpty && center.againCard.isEmpty, "seen once is seen")
    }

    /// Sunday's three new kinds: one each time the app is opened, also after a restart. The Crew's own ones too: they
    /// are only news compared with the last look.
    func testNewKindsComeOneAnOpening() {
        let defaults = UserDefaults(suiteName: "Stage8-\(UUID().uuidString)")!
        let now = Date(timeIntervalSince1970: 1_797_000_000), hour = 3600.0
        let kinds: [BadgeKind] = [.perfectWeek, .fullHouse, .gettingBetter]
        let earned = kinds.enumerated().map { i, kind in
            ClassDomain.Badge(kind: kind, classID: "", classLabel: "", earnedAt: now.addingTimeInterval(-Double(i) * 60),
                              periodStart: now.addingTimeInterval(-7 * 86_400))
        }
        defaults.set([String](), forKey: BadgeCenter.key(fake: false))
        defaults.set(["lab": now.addingTimeInterval(-86_400).timeIntervalSince1970], forKey: BadgeCenter.lookedKey(fake: false))
        for (i, kind) in kinds.enumerated() {
            // Three days between the openings: longer than a badge takes to settle.
            let at = now.addingTimeInterval(Double(i) * 72 * hour + 60), center = BadgeCenter(defaults: defaults)
            center.check(earned, fake: false, crewID: "lab", now: at)
            XCTAssertEqual(center.showing.map(\.kind), [kind])
            center.finish()
            center.check(earned, fake: false, crewID: "lab", now: at.addingTimeInterval(hour))
            XCTAssertTrue(center.showing.isEmpty && center.againCard.isEmpty, "the others wait")
        }
        let last = BadgeCenter(defaults: defaults)
        last.check(earned, fake: false, crewID: "lab", now: now.addingTimeInterval(9 * 24 * hour))
        XCTAssertTrue(last.showing.isEmpty && last.againCard.isEmpty)
    }

    /// The last look is kept for each Crew, and only once everything it found has been seen.
    func testEachCrewHasItsOwnLastLook() {
        let defaults = UserDefaults(suiteName: "Stage8-\(UUID().uuidString)")!
        let day = 86_400.0, start = Date(timeIntervalSince1970: 1_797_000_000)
        func house(_ n: Double) -> ClassDomain.Badge {
            ClassDomain.Badge(kind: .fullHouse, classID: "", classLabel: "", earnedAt: start.addingTimeInterval(n * day),
                              periodStart: start.addingTimeInterval((n - 1) * day))
        }
        let center = BadgeCenter(defaults: defaults)
        func look(_ badges: [ClassDomain.Badge], _ crewID: String, _ at: Double, zone: String = "America/Toronto") -> [Int] {
            center.check(badges, fake: false, crewID: crewID, zone: TimeZone(identifier: zone)!, now: start.addingTimeInterval(at * day))
            XCTAssertTrue(center.showing.isEmpty)
            return center.againCard.map(\.times)
        }
        XCTAssertEqual(look([house(-3)], "a", 0.1), [], "this Crew's first look")
        XCTAssertEqual(look([house(-3), house(-1), house(0)], "b", 0.2), [], "another Crew's history")
        XCTAssertEqual(look([house(-3), house(1)], "a", 1.1), [2])
        // The camera came first, and I'm back four days later: still not seen, so it still comes.
        center.standAside()
        XCTAssertEqual(look([house(-3), house(1)], "a", 5), [2])
        center.againCameUp()
        XCTAssertEqual(look([house(-3), house(1)], "a", 5.1), [])
        XCTAssertEqual(look([house(-3), house(1), house(5)], "a", 5.2, zone: "America/Vancouver"), [], "after a flight")
        XCTAssertEqual(look([house(-3), house(1), house(5), house(6)], "a", 6.1, zone: "America/Vancouver"), [4])
    }
}

/// The whole stage with fake data, as on the phone, and every screen drawn once.
@MainActor
final class Stage8FakeDataTests: XCTestCase {
    private var saved: (fake: Any?, count: Any?) = (nil, nil)

    override func setUp() async throws {
        let d = UserDefaults.standard
        saved = (d.object(forKey: DataFlags.useFakeDataKey), d.object(forKey: DataFlags.fakeCrewCountKey))
        // Fresh fake Crews: what another test signed or changed is gone.
        DataFlags.useFakeData = false
        SocialModel.shared.refresh()
        DataFlags.useFakeData = true
        DataFlags.fakeCrewCount = 2
        AppDataModel.shared.reload()
        try await wait { SocialModel.shared.me != nil && AppDataModel.shared.stats != nil }
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(saved.fake, forKey: DataFlags.useFakeDataKey)
        UserDefaults.standard.set(saved.count, forKey: DataFlags.fakeCrewCountKey)
        SocialModel.shared.refresh()
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done())
    }

    func testLastWeeksPageIsSavedByItself() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pages-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WeekPageStore(directory: directory)
        let center = RecapCenter(defaults: UserDefaults(suiteName: "Stage8-\(UUID().uuidString)")!, pages: store)
        center.check()
        let crewID = try XCTUnwrap(SocialModel.shared.snapshot?.group.id)
        let page = try XCTUnwrap(store.pages(crewID: crewID, fake: true).first)
        let lastWeek = Recaps.lastFinishedWeek(before: .now, calendar: .current)
        XCTAssertEqual(page.weekStart, lastWeek.start)
        XCTAssertFalse(page.winners.isEmpty)
        XCTAssertNotNil(page.photo)
        XCTAssertNotNil(center.onHome(), "and the recap waits on Home")
        center.open(try XCTUnwrap(center.onHome()))
        center.close()
        center.check()
        XCTAssertNil(center.onHome(), "once")
    }

    func testTheFakeReelRunsFromMondayToFriday() throws {
        let lastWeek = Recaps.lastFinishedWeek(before: .now, calendar: .current)
        let recap = try XCTUnwrap(SocialModel.shared.recap(.week, containing: lastWeek.start))
        let story = RecapStory(recap: recap, snapshot: SocialModel.shared.snapshot, me: "alex")
        XCTAssertGreaterThanOrEqual(story.clips.count, 4, "every weekday somebody went")
        XCTAssertEqual(Set(story.clips.map(\.day)).count, story.clips.count)
    }

    /// I open the app on Monday: first Friday's saved classes, a moment later the server's.
    func testFridaysDataDoesntLoseAFullHouse() {
        let day = 86_400.0, friday = Date(timeIntervalSince1970: 1_797_000_000), monday = friday.addingTimeInterval(3 * day)
        let house = ClassDomain.Badge(kind: .fullHouse, classID: "", classLabel: "", earnedAt: friday.addingTimeInterval(0.5 * day),
                                      periodStart: friday.addingTimeInterval(-0.5 * day))
        for isOnline in [true, false] {
            let center = BadgeCenter(defaults: UserDefaults(suiteName: "Stage8-\(UUID().uuidString)")!)
            var crew = BadgeCenter.ShelfCrew(id: "c", version: 1, isLive: true), shelf: [ClassDomain.Badge] = []
            center.crew = { crew }
            center.shelf = { shelf }
            center.recapWaits = { _ in false }
            func open(_ at: Date) {
                center.cameBack()
                center.lookAgain()
                center.look(now: at)
                XCTAssertTrue(center.isDue && center.showing.isEmpty, "more may be coming in")
            }
            open(friday)
            center.look(now: friday.addingTimeInterval(4.5))
            XCTAssertFalse(center.isDue)

            open(monday)
            if !isOnline {
                // No connection: this look sees Friday's data and doesn't count.
                crew.isOnline = false
                center.look(now: monday.addingTimeInterval(5))
                XCTAssertFalse(center.isDue)
                crew.isOnline = true
                open(monday.addingTimeInterval(3600))
            }
            let start = isOnline ? monday : monday.addingTimeInterval(3600)
            crew.version = 2
            shelf = [house]
            center.look(now: start.addingTimeInterval(2))
            XCTAssertTrue(center.isDue, "quiet again first")
            center.look(now: start.addingTimeInterval(6.5))
            XCTAssertEqual(center.showing, [house], "online on Monday: \(isOnline)")
        }
    }

    func testABadgeMomentCanBeShownAgain() {
        BadgeCenter.shared.showNewestAgain()
        XCTAssertEqual(BadgeCenter.shared.showing.count, 1)
        BadgeCenter.shared.finish()
        XCTAssertTrue(BadgeCenter.shared.showing.isEmpty)
    }

    func testSigningKeepsTheDrawing() async throws {
        let social = SocialModel.shared
        let me = try XCTUnwrap(social.me?.id)
        XCTAssertNil(social.signature(me))
        let drawing = SignatureStrokes(strokes: [(0..<40).map { .init(x: Double($0) / 40, y: 0.5) }])
        let shown = try XCTUnwrap(social.settings(at: .now).flatMap(Bet.textToSign))
        // Another text than the one I saw: refused, and nothing is signed.
        let refused = await social.signAgreement(strokes: drawing, seen: "sings karaoke")
        XCTAssertEqual(refused, SocialError.betChanged.message)
        let notFirst = await social.proposeAgreement("sings karaoke", strokes: drawing, seen: "sings karaoke")
        XCTAssertEqual(notFirst, SocialError.notTheFirstBet.message)
        XCTAssertNil(social.signature(me))
        let message = await social.signAgreement(strokes: drawing, seen: shown)
        XCTAssertNil(message)
        try await wait { social.signature(me) != nil }
        XCTAssertEqual(social.signature(me)?.strokes, drawing)
    }

    // MARK: Every screen

    /// Shows a screen in a window as the phone would and draws it, after `change` if there is one. The picture is attached to the test.
    @discardableResult
    private func show(_ name: String, light: Bool = false, wait seconds: Double = 1.2, _ view: some View,
                      then change: (() async throws -> Void)? = nil) async throws -> UIImage {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = light ? .light : .dark
        window.rootViewController = UIHostingController(rootView: view.tendanceTheme())
        window.windowLevel = .alert
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(seconds))
        if let change {
            try await change()
            try await Task.sleep(for: .seconds(seconds))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertGreaterThan(Self.colours(in: image), 3, "\(name) is blank")
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        // GitHub keeps this folder (`rendered-screens`), as for ScreenRenderTests.
        if let folder = ProcessInfo.processInfo.environment["SHOTS_FOLDER"] {
            try image.jpegData(compressionQuality: 0.6)?.write(to: URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("\(name).jpg"))
        }
        return image
    }

    /// How many different colours a tiny copy has: 1 for an empty screen.
    private static func colours(in image: UIImage) -> Int {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let cg = image.cgImage,
              let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return 0 }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        var seen = Set<[UInt8]>()
        for i in 0..<(side * side) { seen.insert(Array(pixels[(i * 4)..<(i * 4 + 3)])) }
        return seen.count
    }

    private static let scribble: [[SignatureStrokes.Point]] = [
        (0...60).map { i in
            let t = Double(i) / 60
            return .init(x: 0.05 + 0.7 * t, y: 0.55 - 0.3 * sin(t * 22) * (1 - 0.5 * t))
        },
    ]

    func testTheBetScreens() async throws {
        try await show("bet-write", WriteBetView(crewName: "Lab Rats", current: ""))
        try await show("bet-sign-first", WriteBetView(crewName: "Lab Rats", current: "", step: .sign, signers: []))
        try await show("bet-signed-first", WriteBetView(crewName: "Lab Rats", current: "", step: .signed, strokes: Self.scribble, signers: []))
        try await show("bet-came-first", WriteBetView(crewName: "Lab Rats", current: "buys everyone coffee", text: "sings one song at karaoke",
            signers: ["jo"], cameFirst: BetCopy.cameFirst("Jo", bet: "buys everyone coffee", hadSigned: true)))
        let paper = BetPaper(text: "buys everyone coffee", smallPrint: BetCopy.smallPrint(crew: "Lab Rats", startsMonday: true),
                             signers: [BetSigner(id: "jo", name: "Jo Park"), BetSigner(id: "sam", name: "sam!!"), BetSigner(id: "ria", name: "Ria M."),
                                       BetSigner(id: "oscar", name: "Oscar", strokes: SignatureStrokes(strokes: Self.scribble))],
                             sittingOut: "Leo is sitting this one out") {
            SignHereBox(strokes: .constant([]), usesName: .constant(false), name: "Maya")
        }
        try await show("bet-paper", ZStack { BetDesk(); paper.padding(.horizontal, 26) })
        try await show("bet-fake", NavigationStack { AgreementView() })
        try await show("bet-fake-light", light: true, NavigationStack { AgreementView() })
        try await show("bet-fake-large", NavigationStack { AgreementView() }.dynamicTypeSize(.accessibility2))

        // A change everyone agreed on for Monday, while the old bet still runs: I'm shown the new one.
        let social = SocialModel.shared
        let me = try XCTUnwrap(social.me?.id)
        func mine() -> SettingProposal? { social.settings(at: .now)?.open.first { $0.change == .agreement(text: "sings one song at karaoke") } }
        // It happens while I'm looking at the old one: the screen says so.
        try await show("bet-changed", NavigationStack { AgreementView() }, then: {
            let proposed = await social.proposeAgreement("sings one song at karaoke")
            XCTAssertNil(proposed)
            try await self.wait { mine() != nil }
            await social.fakeFriendsAccept(try XCTUnwrap(mine()?.id))
            try await self.wait { social.settings(at: .now).flatMap(Bet.textToSign) == "sings one song at karaoke" }
        })
        try await show("bet-coming", NavigationStack { AgreementView() })
        let signed = await social.signAgreement(strokes: SignatureStrokes(strokes: Self.scribble), seen: "sings one song at karaoke")
        XCTAssertNil(signed)
        try await wait { social.signature(me) != nil }
        try await show("bet-coming-signed", NavigationStack { AgreementView() })
    }

    func testTheRecapScreens() async throws {
        let story = LabRats.story()
        func recap(_ story: RecapStory, at step: Int, page: Bool = false) -> RecapScreen {
            RecapScreen(story: story, startAt: step, showsPage: page, onClose: {}, onSeeBoard: {})
        }
        try await show("reel-monday", recap(story, at: 0))
        try await show("reel-wednesday", light: true, recap(story, at: 2))
        try await show("reel-winner", recap(story, at: 5))
        try await show("reel-winner-long", recap(LabRats.story(LabRats.snapshot(bet: "Lowest weekly % buys the group coffee on Monday.")), at: 5))
        try await show("reel-winner-large", recap(story, at: 5).dynamicTypeSize(.accessibility3))
        try await show("week-page", recap(story, at: 5, page: true))
        // A badge on the photo: in the reel and on the page.
        var stuck = LabRats.photo("jo", 0, "CHEM 110", caption: "front row for once")
        stuck.badge = .earlyBird
        stuck.badgePosition = BadgePosition(x: 0.669, y: 0.533)
        let badged = LabRats.story(LabRats.snapshot(posts: [stuck]))
        try await show("reel-badge", recap(badged, at: 0))
        try await show("reel-badge-selfie", ReelClipView(clip: LabRats.story(LabRats.snapshot(posts: [LabRats.cornerBadge])).clips[0],
                                                         story: badged, selfie: LabRats.colour(.systemTeal)).ignoresSafeArea())
        try await show("week-page-badge", recap(badged, at: 1, page: true))
        // Nobody went; and everyone did equally well.
        var asleep = LabRats.snapshot()
        for i in asleep.summaries.indices { asleep.summaries[i].status = .missed; asleep.summaries[i].minutesPresent = 0 }
        try await show("reel-nobody", recap(LabRats.story(asleep), at: 5))
        try await show("week-page-nobody", recap(LabRats.story(asleep), at: 5, page: true))
        var tied = LabRats.story()
        tied.recap.winners = LabRats.order
        tied.recap.stake = .init(text: "buys everyone coffee", inTheBet: LabRats.order, onTheHook: LabRats.order)
        tied.page?.winners = LabRats.order.map { .init(memberID: $0, name: LabRats.names[$0]!, attended: 9, counted: 9) }
        try await show("reel-tied", recap(tied, at: 5))
        try await show("week-page-tied", recap(tied, at: 5, page: true))
        // A perfect week for everyone in the bet.
        tied.recap.stake = .init(text: "buys everyone coffee", inTheBet: LabRats.order, onTheHook: [], isPerfect: true)
        try await show("reel-perfect", recap(tied, at: 5))
        try await show("week-page-large", recap(story, at: 5, page: true).dynamicTypeSize(.accessibility2))
        let social = SocialModel.shared
        let lastWeek = Recaps.lastFinishedWeek(before: .now, calendar: .current)
        let fake = try XCTUnwrap(social.recap(.week, containing: lastWeek.start))
        try await show("reel-long", recap(LabRats.story(LabRats.snapshot(posts: [LabRats.photo("jo", 0, "CHEM 110",
            caption: "the prof brought donuts so I forgive the eight am")])), at: 0).dynamicTypeSize(.accessibility3))
        try await show("reel-fake", RecapScreen(recap: fake, onClose: {}, onSeeBoard: {}))
        let page = try XCTUnwrap(story.page)
        XCTAssertNotNil(shareableImage(WeekPageSheet(page: page).frame(width: 402).background(Printed.page)))
    }

    func testTheBadgeScreens() async throws {
        let now = Date()
        let badge = ClassDomain.Badge(kind: .earlyBird, classID: "", classLabel: "", earnedAt: now, periodStart: now.addingTimeInterval(-7 * 86_400))
        try await show("badge-new", NewBadgeView(badge: badge, others: ["Jo"], crewSize: 6, hasPhoto: true, onWear: {}, onPhoto: {}, onClose: {}))
        try await show("badge-new-error", NewBadgeView(badge: badge, others: ["Jo"], crewSize: 6, hasPhoto: true, error: "Wear up to 3 badges.",
                                                       onWear: {}, onPhoto: {}, onClose: {}))
        try await show("badge-new-large", NewBadgeView(badge: badge, others: ["Jo"], crewSize: 6, hasPhoto: true, onWear: {}, onPhoto: {}, onClose: {})
            .dynamicTypeSize(.accessibility2))
        try await show("badge-on-photo", PlaceBadgeView(kind: .earlyBird, item: LabRats.photo("me", 0, "BIO 201", caption: "first one here, again"),
                                                        crewID: nil, onClose: {}, onDone: {}))
        // Left at the very bottom before: it moves up above the words.
        var low = LabRats.photo("me", 0, "BIO 201", caption: "first one here, again and again and again")
        low.badge = .earlyBird
        low.badgePosition = BadgePosition(x: 0.5, y: 1)
        try await show("badge-on-photo-low", PlaceBadgeView(kind: .earlyBird, item: low, crewID: nil, onClose: {}, onDone: {}))
        try await show("badge-shelf", BadgeShelfView())
        try await show("badge-shelf-light", light: true, BadgeShelfView())
        try await show("badge-shelf-large", BadgeShelfView().dynamicTypeSize(.accessibility2))
        func many(_ counts: [(BadgeKind, Int)]) -> [ClassDomain.Badge] {
            counts.flatMap { kind, times in
                (1...times).map { n in
                    let end = now.addingTimeInterval(-Double(n) * 7 * 86_400)
                    return ClassDomain.Badge(kind: kind, classID: "", classLabel: "", earnedAt: end, periodStart: end.addingTimeInterval(-7 * 86_400))
                }
            }
        }
        let year = BadgeShelfView.Sample(badges: many([(.perfectWeek, 15), (.earlyBird, 9), (.comeback, 1), (.fullMonth, 3), (.fullHouse, 104),
                                                       (.tenStreak, 12), (.sleepInSpecialist, 2)]) + [badge],
                                         worn: [.perfectWeek, .earlyBird])
        try await show("badge-shelf-counts", BadgeShelfView(sample: year))
        try await show("badge-shelf-counts-light", light: true, BadgeShelfView(sample: year))
        try await show("badge-shelf-counts-large", BadgeShelfView(sample: year).dynamicTypeSize(.accessibility5))
        try await show("badge-shelf-empty", BadgeShelfView(sample: .init()))
        try await show("badge-shelf-empty-light", light: true, BadgeShelfView(sample: .init()))
        try await show("badge-new-twice", NewBadgeView(badge: badge, times: 2, others: ["Jo"], crewSize: 6, hasPhoto: true,
                                                       onWear: {}, onPhoto: {}, onClose: {}))
        let perfect = BadgeShelf.Again(badge: year.badges[0], times: 15), early = BadgeShelf.Again(badge: badge, times: 9)
        let house = BadgeShelf.Again(badge: many([(.fullHouse, 1)])[0], times: 104)
        func cards() -> some View {
            VStack(spacing: 30) {
                BadgeAgainCard(badges: [perfect]) {}
                BadgeAgainCard(badges: [perfect, early, house]) {}
                BadgeRow(badges: [.init(kind: .perfectWeek, times: 15), .init(kind: .earlyBird, times: 9), .init(kind: .comeback, times: 1),
                                  .init(kind: .fullHouse, times: 104)])
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        }
        try await show("badge-again", cards())
        try await show("badge-again-light", light: true, cards())
        try await show("badge-again-large", cards().dynamicTypeSize(.accessibility5))
        try await show("badge-icons", VStack {
            ForEach(BadgeKind.allCases, id: \.self) { kind in
                HStack { BadgeSquare(kind: kind, size: 60); MissingBadgeSquare(kind: kind); Text(BadgeWords.title(kind)) }
            }
        })
    }
}
