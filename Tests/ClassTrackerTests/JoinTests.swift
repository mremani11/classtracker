import XCTest
import SwiftUI
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

/// The tabs, the camera, the recap and the badges as one app, with the real screens and fake data.
@MainActor
final class JoinTests: XCTestCase {
    private var social: SocialModel { SocialModel.shared }
    private var recaps: RecapCenter { RecapCenter.shared }
    private var badges: BadgeCenter { BadgeCenter.shared }
    private var badgeKey: String { BadgeCenter.key(fake: true) }
    private let recapKey = "recap.seenWeekStart.circle-1"
    private var window: UIWindow?

    override func setUp() async throws {
        DataFlags.useFakeData = true
        DataFlags.fakeCrewCount = 2
        for key in [recapKey, badgeKey, BadgeCenter.lookedKey(fake: true), BadgeCenter.zoneKey(fake: true)] { UserDefaults.standard.removeObject(forKey: key) }
        social.restartFakeCrews()
        badges.cameBack()   // a new opening of the app for every test
        badges.recapWaits = { _ in false }   // the fake Crew always has one; `useTheRealRecap` for the tests about it
        TabRouter.shared.select(.home)
        try await until { self.social.me != nil && self.social.crewSnapshots.count == 2 && AppDataModel.shared.stats != nil }
    }

    override func tearDown() async throws {
        await ScreenCloser.closeAll()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        PhotoRouter.shared.cameraRequest = nil
        Swiping.shared.reset()   // a failed test can leave a finger down
        recaps.interrupted()
        badges.finish()
        badges.shelf = BadgeCenter.liveShelf
        badges.recapWaits = BadgeCenter.liveRecapWaits
        recaps.comesInBitByBit = RecapCenter.liveComesInBitByBit
        badges.cameBack()
        TabRouter.shared.stories = nil
        TabRouter.shared.select(.home)
        for key in [recapKey, badgeKey, BadgeCenter.lookedKey(fake: true), BadgeCenter.zoneKey(fake: true), DataFlags.useFakeDataKey, DataFlags.fakeCrewCountKey] { UserDefaults.standard.removeObject(forKey: key) }
        social.restartFakeCrews()
    }

    /// As long as it takes: how fast the simulator is proves nothing.
    private func until(_ what: String = "never happened", line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<1500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), what, line: line)
    }

    /// Longer than it takes a badge to come by itself.
    private func aMoment() async throws { try await Task.sleep(for: .seconds(2.5)) }

    private func show(_ screen: some View) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        Swiping.shared.width = 0   // the last test's: only this window says that it's laid out
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: screen.tendanceTheme().environment(\.scenePhase, .active))
        window.makeKeyAndVisible()
        self.window = window
    }

    private var open: UIViewController? { window?.rootViewController?.presentedViewController }

    /// This week's Monday, 10 in the morning.
    private var monday: Date { Recaps.lastFinishedWeek(before: .now, calendar: social.calendar).end.addingTimeInterval(10 * 3600) }

    /// The app's own rule, as on Monday whatever day the tests run: by Wednesday a recap no longer goes first.
    private func useTheRealRecap() { badges.recapWaits = { [monday = self.monday] _ in BadgeCenter.liveRecapWaits(at: monday) } }

    /// I leave the app and come back.
    private func openAgain() {
        badges.cameBack()
        badges.lookAgain()
    }

    private func isRemembered(_ badge: ClassDomain.Badge) -> Bool {
        (UserDefaults.standard.stringArray(forKey: badgeKey) ?? []).contains(badge.id)
    }

    /// One badge, earned just now.
    private func earnABadge(at earnedAt: Date = .now.addingTimeInterval(-60)) -> ClassDomain.Badge {
        let badge = ClassDomain.Badge(kind: .comeback, classID: "", classLabel: "", earnedAt: earnedAt,
                                      periodStart: earnedAt.addingTimeInterval(-86_400))
        badges.shelf = { [badge] }
        badges.lookAgain()
        return badge
    }

    // MARK: The recap goes first

    /// The app's own rule (`RecapCenter.goesFirst`), with the clock in hand: no badge while last week is still coming
    /// in, none on Monday with a recap I haven't watched, and on Wednesday it comes, in the same opening of the app.
    func testTheRecapGoesFirstUntilWednesday() {
        badges.recapWaits = BadgeCenter.liveRecapWaits
        recaps.comesInBitByBit = { true }   // as with a real Crew
        let monday = self.monday
        recaps.check(now: monday.addingTimeInterval(7 * 86_400))   // lets go of the one the made-up Crew has at once
        recaps.cameBack()
        let settled = monday.addingTimeInterval(RecapSettling.quiet + 1), wednesday = monday.addingTimeInterval(2 * 86_400)
        let badge = earnABadge(at: monday.addingTimeInterval(-86_400))

        recaps.check(now: monday)
        XCTAssertNil(recaps.onHome(now: monday), "more of last week may be coming in")
        XCTAssertTrue(recaps.goesFirst(at: monday))
        badges.look(now: monday)
        XCTAssertTrue(badges.isDue && badges.showing.isEmpty && badges.againCard.isEmpty, "no badge before we know")

        recaps.check(now: settled)
        XCTAssertNotNil(recaps.onHome(now: settled))
        XCTAssertTrue(recaps.goesFirst(at: settled))
        badges.look(now: settled)
        XCTAssertTrue(badges.isDue && badges.showing.isEmpty && badges.againCard.isEmpty, "the recap waits")

        XCTAssertNotNil(recaps.onHome(now: wednesday), "never watched")
        XCTAssertFalse(recaps.goesFirst(at: wednesday), "but no longer on Home")
        badges.look(now: wednesday)
        XCTAssertEqual(badges.showing, [badge])
    }

    // MARK: A Monday

    /// The recap first, then in each opening of the app at most one badge full screen, until none is left.
    func testAMonday() async throws {
        useTheRealRecap()
        let badge = earnABadge(), second = ClassDomain.Badge(kind: .gettingBetter, classID: "", classLabel: "", earnedAt: .now.addingTimeInterval(-120),
                                                             periodStart: .now.addingTimeInterval(-86_400))
        UserDefaults.standard.set([String](), forKey: badgeKey)   // not the first look ever, which has only one
        UserDefaults.standard.set(["circle-1": Date.now.timeIntervalSince1970], forKey: BadgeCenter.lookedKey(fake: true))
        badges.shelf = { [badge, second] }
        try show(MainTabView().cameraRouting())

        // The app opens: last week's recap waits on Home. Nothing opens by itself, neither the recap nor a badge.
        try await until("the recap waits") { self.recaps.onHome() != nil }
        try await aMoment()
        XCTAssertNil(recaps.turn.open)
        XCTAssertTrue(badges.showing.isEmpty && badges.againCard.isEmpty, "the recap goes first")
        XCTAssertNil(open)
        XCTAssertTrue(badges.isDue, "they wait their turn")

        // I open it and close it: watched. No badge straight after it.
        recaps.open(try XCTUnwrap(recaps.onHome()))
        try await until("the recap opens") { self.recaps.turn.open?.isUp == true && self.open != nil }
        try await aMoment()
        XCTAssertTrue(badges.showing.isEmpty, "not over the recap")
        recaps.close()
        XCTAssertNil(recaps.onHome())
        try await until("back on Home") { self.open == nil && !self.badges.isDue }
        XCTAssertTrue(badges.showing.isEmpty, "not in this opening any more")
        XCTAssertFalse(isRemembered(badge) || isRemembered(second), "and not lost")

        // The next opening: one badge.
        openAgain()
        try await until("the first badge comes up") { self.badges.showing == [badge] && self.open != nil }
        let moment = open

        // The reminder: the camera takes the badge's place, and the badge hasn't been seen.
        PhotoRouter.shared.openCamera(occurrenceID: "bio:20260115")
        try await until("the camera opens") { PhotoRouter.shared.cameraRequest != nil && self.open != nil && self.open !== moment }
        XCTAssertTrue(badges.showing.isEmpty)
        XCTAssertFalse(isRemembered(badge), "cut short isn't seen")
        try await aMoment()
        XCTAssertTrue(badges.showing.isEmpty, "never two at once")

        // The camera closes: the badge comes back, once, and the other one still waits.
        PhotoRouter.shared.cameraRequest = nil
        try await until("the badge comes back") { self.badges.showing == [badge] && self.open != nil }
        badges.finish()
        try await until { self.open == nil }
        badges.lookAgain()
        try await until("it has looked") { !self.badges.isDue }
        XCTAssertTrue(badges.showing.isEmpty, "one an opening")
        XCTAssertTrue(isRemembered(badge))
        XCTAssertFalse(isRemembered(second))

        // The opening after that: the other one. Then there's nothing left.
        openAgain()
        try await until("then the other one") { self.badges.showing == [second] && self.open != nil }
        badges.finish()
        try await until { self.open == nil }
        openAgain()
        try await until("it has looked") { !self.badges.isDue }
        XCTAssertTrue(badges.showing.isEmpty)
        recaps.check()
        XCTAssertNil(recaps.onHome(), "watched once is watched")
    }

    func testTheCameraOverTheRecapLeavesItWaiting() async throws {
        badges.shelf = { [] }
        try show(MainTabView().cameraRouting())
        try await until { self.recaps.onHome() != nil }
        recaps.open(try XCTUnwrap(recaps.onHome()))
        try await until { self.recaps.turn.open?.isUp == true && self.open != nil }
        let recap = open
        PhotoRouter.shared.openCamera(occurrenceID: "bio:20260115")
        try await until("the camera opens") { PhotoRouter.shared.cameraRequest != nil && self.open != nil && self.open !== recap }
        XCTAssertNil(recaps.turn.open)
        XCTAssertNotNil(recaps.onHome(), "I haven't seen it")
        XCTAssertNil(UserDefaults.standard.object(forKey: recapKey))
    }

    /// "See the Crew": the recap closes and Home leaves the window in the same step.
    func testFromTheRecapToTheBoard() async throws {
        badges.shelf = { [] }
        recaps.check()
        try show(MainTabView().cameraRouting())
        try await until { self.recaps.onHome() != nil }
        recaps.open(try XCTUnwrap(recaps.onHome()))
        try await until { self.recaps.turn.open?.isUp == true && self.open != nil }
        recaps.close()
        TabRouter.shared.openBoard()
        try await until("the recap goes") { self.open == nil }
        XCTAssertNil(recaps.turn.open)
        XCTAssertEqual(TabRouter.shared.tab, .board)
    }

    func testABadgeWaitsForStories() async throws {
        let badge = earnABadge()
        TabRouter.shared.openStories()
        try show(MainTabView().cameraRouting())
        try await until("Stories fill the screen") { Swiping.shared.landed != nil }
        try await aMoment()
        XCTAssertTrue(badges.showing.isEmpty)
        XCTAssertNil(open)
        TabRouter.shared.stories = nil
        try await until("after Stories") { self.badges.showing == [badge] && self.open != nil }
    }

    /// It was already on its way up when I tapped a photo.
    func testABadgeThatIsJustComingUpMakesWayForStories() async throws {
        let badge = earnABadge()
        try show(MainTabView().cameraRouting())
        try await until("it's laid out") { Swiping.shared.width > 0 }
        badges.look()
        XCTAssertEqual(badges.showing, [badge])
        TabRouter.shared.openStories()
        try await until("it makes way") { self.badges.showing.isEmpty && self.open == nil }
        XCTAssertTrue(badges.isDue)
        XCTAssertFalse(isRemembered(badge), "not seen")
        try await aMoment()
        XCTAssertNotNil(TabRouter.shared.stories)
        XCTAssertNil(open, "nor does its cover come after all")
        TabRouter.shared.stories = nil
        try await until("it comes after them") { self.badges.showing == [badge] && self.open != nil }
    }

    /// Nothing changes for the tabs then: Stories were open the first time they're drawn.
    func testABadgeMakesWayForStoriesThatWereOpenFirst() async throws {
        let badge = earnABadge()
        badges.look()
        XCTAssertEqual(badges.showing, [badge])
        TabRouter.shared.openStories()
        try show(MainTabView().cameraRouting())
        try await until("it makes way") { self.badges.showing.isEmpty && self.open == nil }
        XCTAssertTrue(badges.isDue)
        XCTAssertFalse(isRemembered(badge), "not seen")
        try await until("Stories fill the screen") { Swiping.shared.landed != nil }
        try await aMoment()
        XCTAssertNil(open, "nor does its cover come after all")
        TabRouter.shared.stories = nil
        try await until("it comes after them") { self.badges.showing == [badge] && self.open != nil }
    }

    /// The badge is asked for and put aside in the same moment, before the screen has redrawn: it still comes.
    func testABadgePutAsideBeforeTheScreenRedrawsStillComes() async throws {
        let badge = earnABadge()
        var looks = 0
        badges.shelf = { [badges] in
            looks += 1
            // In the same turn of the run loop, so after this look has ended and before anything is drawn. A `Task` comes too late.
            if looks == 1 { RunLoop.main.perform { MainActor.assumeIsolated { badges.standAside() } } }
            return [badge]
        }
        try show(MainTabView().cameraRouting())
        try await until("it's put aside") { looks == 1 && self.badges.showing.isEmpty && self.badges.isDue }
        try await until("it comes back") { self.badges.showing == [badge] && self.open != nil }
        XCTAssertEqual(looks, 2)
    }

    /// One earned again: its small card lies over the pages, so never over Stories.
    func testTheSmallCardNeitherStartsNorStaysOverStories() async throws {
        let now = Date.now, week = 7 * 86_400.0
        func perfect(_ weeksAgo: Double) -> ClassDomain.Badge {
            ClassDomain.Badge(kind: .perfectWeek, classID: "", classLabel: "", earnedAt: now.addingTimeInterval(-weeksAgo * week - 60),
                              periodStart: now.addingTimeInterval(-(weeksAgo + 1) * week - 60))
        }
        let old = perfect(3), new = perfect(0)
        UserDefaults.standard.set([old.id], forKey: badgeKey)
        UserDefaults.standard.set(["circle-1": now.timeIntervalSince1970], forKey: BadgeCenter.lookedKey(fake: true))
        func isSeen() -> Bool { (UserDefaults.standard.stringArray(forKey: badgeKey) ?? []).contains(new.id) }
        badges.shelf = { [old, new] }
        badges.lookAgain()

        TabRouter.shared.openStories()
        try show(MainTabView().cameraRouting())
        try await until("Stories fill the screen") { Swiping.shared.landed != nil }
        try await aMoment()
        XCTAssertTrue(badges.againCard.isEmpty, "it doesn't start")
        XCTAssertTrue(badges.isDue)
        XCTAssertFalse(isSeen())

        TabRouter.shared.stories = nil
        try await until("it comes after them") { self.badges.againCard.map(\.times) == [2] && isSeen() }

        // I open a photo: the card goes at once, and once seen it stays away.
        TabRouter.shared.openStories()
        for _ in 0..<50 where !badges.againCard.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(badges.againCard.isEmpty, "it doesn't stay, long before its own time is over")
        TabRouter.shared.stories = nil
        try await aMoment()
        XCTAssertTrue(badges.againCard.isEmpty)
        XCTAssertFalse(badges.isDue)
    }

    /// Home's recap doesn't come up over Stories; the one at the end of Stories does.
    func testTheRecapAndStories() throws {
        recaps.check()
        let card = try XCTUnwrap(recaps.onHome())
        TabRouter.shared.openStories()
        recaps.open(card)
        XCTAssertNil(recaps.turn.open)
        XCTAssertNotNil(recaps.onHome(), "it goes on waiting")
        recaps.open(card, fromStories: true)
        XCTAssertNotNil(recaps.turn.open)
        recaps.close()
        XCTAssertNil(recaps.onHome(), "watched there is watched")
    }

    /// The badge and I ask for the screen at the same moment, and what I tapped wins.
    func testTappingTheRecapPutsAWaitingBadgeAside() throws {
        let badge = earnABadge()
        recaps.check()
        badges.look()
        XCTAssertEqual(badges.showing, [badge])
        recaps.open(try XCTUnwrap(recaps.onHome()))
        XCTAssertTrue(badges.showing.isEmpty)
        XCTAssertTrue(badges.isDue, "it comes after")
        XCTAssertNotNil(recaps.turn.open)
        badges.look()
        XCTAssertTrue(badges.showing.isEmpty, "the recap is about to come up")
    }

    /// Played at the end of Stories counts as this opening's full screen too.
    func testNoBadgeStraightAfterTheRecapInStories() throws {
        useTheRealRecap()
        let badge = earnABadge()
        recaps.check()
        recaps.watched(try XCTUnwrap(recaps.onHome()))
        badges.look()
        XCTAssertFalse(badges.isDue)
        XCTAssertTrue(badges.showing.isEmpty)
        openAgain()
        badges.look()
        XCTAssertEqual(badges.showing, [badge])
    }

    // MARK: Photos: opened from anywhere, closed to where I was

    func testStoriesComeUpOverThePageAndCloseToIt() async throws {
        badges.shelf = { [] }
        let router = TabRouter.shared, swiping = Swiping.shared
        try show(MainTabView().cameraRouting())
        try await until("it's laid out") { swiping.width > 0 }
        for tab in TabRouter.Tab.allCases {
            router.select(tab)
            router.openStories(crewID: router.homeCrewID)
            XCTAssertFalse(router.isOnScreen(tab))
            try await until("they fill the screen, without the bar") { swiping.landed == router.stories?.id && swiping.isBarAway }
            swiping.closeStories()
            try await until("closed") { router.stories == nil && !swiping.isBarAway }
            XCTAssertEqual(router.tab, tab)
            XCTAssertTrue(router.isOnScreen(tab))
        }
    }

    // MARK: The recap waits

    func testIgnoredUntilTheNextMonday() throws {
        let calendar = Calendar.current
        recaps.check()
        let first = try XCTUnwrap(recaps.onHome())
        let nextWeek = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: .now))
        XCTAssertNil(recaps.onHome(now: nextWeek), "not on Home any more, before anything has loaded")
        recaps.check(now: nextWeek)
        let second = try XCTUnwrap(recaps.onHome(now: nextWeek), "the next one can come")
        XCTAssertEqual(second.recap.interval.start, calendar.date(byAdding: .day, value: 7, to: first.recap.interval.start))
    }

    func testHomeFollowsTheCrewWhileItWaits() async throws {
        recaps.check()
        let before = try XCTUnwrap(recaps.onHome()).recap
        let winners = Set(before.winners)
        await social.changeFakeCrew("circle-1") { crew in
            for i in crew.summaries.indices where winners.contains(crew.summaries[i].memberID)
                && before.interval.start <= crew.summaries[i].scheduledStart && crew.summaries[i].scheduledStart < before.interval.end {
                crew.summaries[i].status = .missed
                crew.summaries[i].minutesPresent = 0
                crew.summaries[i].photoID = nil
                crew.summaries[i].classPhotoTaken = false
            }
        }
        try await until("Home follows") { self.recaps.onHome().map { Set($0.recap.winners).isDisjoint(with: winners) } ?? false }
        XCTAssertEqual(recaps.onHome()?.recap, social.recap(.week, containing: before.interval.start), "what the Crew's data says")
    }

    func testOnlyTheCrewOnScreensRecap() async throws {
        recaps.check()
        XCTAssertEqual(recaps.onHome()?.crewID, "circle-1")
        social.selectCrew("circle-2")
        XCTAssertNil(recaps.onHome().flatMap { $0.crewID == "circle-1" ? $0 : nil })
        social.selectCrew("circle-1")
        try await until { self.recaps.onHome()?.crewID == "circle-1" }
    }

    // MARK: Cancelled (fix round 2)

    private func request(hours: Double = 20) -> CancellationRequest {
        let start = Date.now.addingTimeInterval(hours * 3600)
        return CancellationRequest(sessionID: "bio-alex:\(UUID().uuidString)", classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                                   scheduledEnd: start.addingTimeInterval(3000))
    }

    func testACrewThatFailsLateCanBeToldAgain() async throws {
        let request = request()
        social.unreachableFakeCrews = ["circle-2": 1]
        let posting = Task { await social.postCancellationEverywhere(request) }
        try await until("off in the Crew on screen, long before the other one has answered") {
            CrewScreens.myCancelledClasses.contains(request.sessionID)
        }
        XCTAssertTrue(PostCancellationView.canPost(request, now: .now), "the row stays")
        let problem = await posting.value
        XCTAssertEqual(problem?.hasPrefix("Posted to Front Row Club. Not posted to Lab Rats: "), true, problem ?? "no problem")
        XCTAssertEqual(PostCancellationView.crewsWithout(request), ["Lab Rats"])
        social.unreachableFakeCrews = [:]
        let again = await social.postCancellationEverywhere(request)
        XCTAssertNil(again)
        try await until { !PostCancellationView.canPost(request, now: .now) }
    }

    func testTheSheetStaysWhenTheClassTurnsOff() async throws {
        let now = Date(), week = Scoring.weekInterval(containing: now, calendar: .current)
        let open = MeCalendar.classes(in: week, now: now).last { c in
            c.mark != .off && !c.classID.isEmpty && Cancellations.canPost(scheduledStart: c.start, scheduledEnd: c.end, at: now)
        }
        guard let item = open else { throw XCTSkip("no class to cancel this late in the week") }
        let request = CancellationRequest(sessionID: item.id, classID: item.classID, classLabel: item.label, scheduledStart: item.start,
                                          scheduledEnd: item.end)
        try show(MeTab(selected: item.id, cancelling: request))
        try await until { self.open != nil }
        let sheet = self.open
        social.unreachableFakeCrews = ["circle-2": 0.1]
        _ = await social.postCancellationEverywhere(request)
        try await until("the class is off") {
            MeCalendar.classes(in: week, now: .now).contains { $0.id == item.id && $0.mark == .off && $0.isCancelled }
        }
        try await Task.sleep(for: .seconds(1))
        XCTAssertNotNil(sheet)
        XCTAssertTrue(self.open === sheet, "still there to say what went wrong")
    }

    func testACrewThatAlreadyHasItCounts() async throws {
        let request = request()
        for _ in 0..<2 {
            let problem = await social.postCancellation(request, in: "circle-2")
            XCTAssertNil(problem)
        }
        try await until { self.social.crewSnapshots["circle-2"]?.cancellations.contains { $0.sessionID == request.sessionID } == true }
        XCTAssertEqual(social.crewSnapshots["circle-2"]?.cancellations.filter { $0.sessionID == request.sessionID }.count, 1)
    }

    // MARK: Just after class (fix round 2)

    func testWhichClassesAreFromBeforeTheTimetable() {
        let saved = AppGroup.defaults.object(forKey: ResultBackfill.meetingsKey)
        defer { AppGroup.defaults.set(saved, forKey: ResultBackfill.meetingsKey) }
        let added = Date(timeIntervalSince1970: 1_768_500_000)
        ResultBackfill.noteMeetings(["join#r0#d2"], at: added)
        func planned(_ id: String, _ hours: Double) -> PlannedClass {
            PlannedClass(id: id, classID: "join", classLabel: "BIO", scheduledStart: added.addingTimeInterval(hours * 3600),
                         scheduledEnd: added.addingTimeInterval(hours * 3600 + 3000))
        }
        let before = planned("join#r0#d2:20260114", -24), after = planned("join#r0#d2:20260116", 24), unknown = planned("other:20260114", -24)
        XCTAssertEqual(ResultBackfill.predating([before, after, unknown]), [before.id])
    }

    // MARK: Badges on photos

    func testWhereTheSelfieIsAndTheBadgeNot() throws {
        let view = CGSize(width: 402, height: 452)
        let selfie = SelfieSpot(height: 93, top: 108).frame(in: view)
        XCTAssertEqual(selfie, CGRect(x: 402 - 16 - 71, y: 108, width: 71, height: 93))
        var item = FeedItem(id: "photo:a", memberID: "jo", createdAt: .now, kind: .photo(photoID: "a", sessionID: nil))
        XCTAssertNil(SharedPhotoView.Sticker(item, size: 72))
        item.badge = .earlyBird
        let sticker = try XCTUnwrap(SharedPhotoView.Sticker(item, size: 72))
        XCTAssertEqual(sticker.position, .defaultCorner)
        // Home, and Stories (bigger, on the whole screen): it never touches the selfie.
        for (view, size, spot) in [(view, 72.0, SelfieSpot(height: 93, top: 108)),
                                   (CGSize(width: 402, height: 770), 128.0, SelfieSpot(height: 107, top: 146))] {
            let photo = PhotoPlacement(photo: nil, in: view), room = size * 144 / 128, selfie = spot.frame(in: view)
            for y in stride(from: 0.0, through: 1, by: 0.05) {
                let at = photo.keepingInside(photo.point(BadgePosition(x: sticker.position.x, y: y)), size: room, clearOf: selfie)
                let badge = CGRect(x: at.x - room / 2, y: at.y - room / 2, width: room, height: room)
                XCTAssertFalse(badge.insetBy(dx: 0.01, dy: 0.01).intersects(selfie), "\(y) in \(view)")
            }
        }
    }
}
