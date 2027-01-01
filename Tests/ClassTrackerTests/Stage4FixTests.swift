import XCTest
import SwiftUI
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Fix round 1 of stage 4: real-life states that tidy fake data hid.
@MainActor
final class Stage4FixTests: XCTestCase {
    private var social: SocialModel { SocialModel.shared }

    override func setUp() async throws {
        DataFlags.useFakeData = true
        DataFlags.fakeCrewCount = 2
        social.restartFakeCrews()
        try await until { self.social.me != nil && self.social.crewSnapshots.count == 2 }
    }

    override func tearDown() async throws {
        TabRouter.shared.stories = nil
        TabRouter.shared.select(.home)
        SeenPhotosStore.shared.forgetAll()
        for key in [DataFlags.useFakeDataKey, DataFlags.fakeCrewCountKey, FakePreview.oldClassKey, FakePreview.whitePhotosKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        social.restartFakeCrews()
        SyncProvider.shared.selectFake("circle-1")
    }

    private func until(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<150 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), "never happened", file: file, line: line)
    }

    // MARK: The picked Crew (2)

    /// A router with a Crew remembered on this phone, without the real one.
    private final class Remembered {
        var mine: [String]
        var saved: String?
        init(_ mine: [String], saved: String? = nil) {
            self.mine = mine
            self.saved = saved
        }

        @MainActor var router: TabRouter {
            TabRouter(myCrewIDs: { self.mine }, savedCrewID: { self.saved }, save: { self.saved = $0 })
        }
    }

    func testAPickedCrewThatIsGoneMeansMyFirst() {
        let phone = Remembered(["a", "b"])
        let router = phone.router
        XCTAssertEqual(router.homeCrewID, "a", "nothing picked yet, also after \u{201C}All\u{201D} in an older version")
        router.pick("b")
        XCTAssertEqual(router.homeCrewID, "b")
        XCTAssertEqual(phone.saved, "b", "so the Board shows it too, and so does the app next time")
        router.openStories(crewID: router.homeCrewID)
        XCTAssertEqual(router.stories?.crewID, "b")
        phone.mine = ["a"]
        XCTAssertEqual(router.homeCrewID, "a", "I left it")
        router.stories = nil
        router.openStories(crewID: "b", start: .person("jo"))
        XCTAssertNotNil(router.stories)
        XCTAssertNil(router.stories?.crewID, "Stories of all my Crews, not of nobody's")
        router.openStories(crewID: "a")
        XCTAssertEqual(router.stories?.crewID, "a")
        router.pick("b")
        XCTAssertEqual(router.homeCrewID, "a", "a Crew that isn't mine can't be picked")
        phone.mine = []
        XCTAssertNil(router.homeCrewID)
    }

    /// Three tabs. Photos aren't one: they open over the page I'm on, and closed they leave me there.
    func testTabsAndStories() throws {
        XCTAssertEqual(TabRouter.Tab.allCases, [.home, .board, .me])
        let router = Remembered(["a", "b"], saved: "b").router
        XCTAssertEqual(router.tab, .home, "the app always opens on Home")
        XCTAssertNil(router.stories)
        XCTAssertTrue(router.isOnScreen(.home))
        // Home's photo, a friend's page and the end of another Crew all open them this way.
        for tab in TabRouter.Tab.allCases {
            router.select(tab)
            for start: StoryRun.Start? in [nil, .person("jo"), .photo("x")] {
                router.openStories(crewID: router.homeCrewID, start: start)
                XCTAssertEqual(router.stories?.crewID, "b")
                XCTAssertEqual(router.tab, tab, "where they go back to")
                XCTAssertFalse(router.isOnScreen(tab), "an alert that wants Home finds the photos first")
                router.stories = nil
                XCTAssertTrue(router.isOnScreen(tab))
            }
        }
        router.openStories(crewID: "b")
        let first = try XCTUnwrap(router.stories?.id)
        router.openStories(crewID: "a")
        XCTAssertNotEqual(router.stories?.id, first, "another Crew at the end: afresh")
        router.openBoard(crewID: "a")
        XCTAssertNil(router.stories)
        XCTAssertEqual(router.tab, .board)
        XCTAssertEqual(router.homeCrewID, "a", "Home and the Crew page show the same Crew")
    }

    /// Nothing of the old four tabs was ever saved, only which Crew: it still counts.
    func testWhatTheOldVersionSavedStillCounts() {
        let old = Remembered(["a", "b"], saved: "b").router
        XCTAssertEqual(old.tab, .home)
        XCTAssertEqual(old.homeCrewID, "b")
        XCTAssertEqual(BadgeCenter.key(fake: false), "badges.seen.v1")
        XCTAssertEqual(BadgeCenter.lookedKey(fake: false), "badges.seen.v1.looked")
        // A recap I watched in the old version doesn't come back, and a badge it showed isn't new.
        let defaults = UserDefaults(suiteName: "Old-\(UUID().uuidString)")!, week = Date(timeIntervalSince1970: 1_797_000_000)
        defaults.set(week, forKey: "recap.seenWeekStart.a")
        XCTAssertTrue(RecapCenter(defaults: defaults).hasWatched(week, crewID: "a"))
        let badge = ClassDomain.Badge(kind: .comeback, classID: "", classLabel: "", earnedAt: week, periodStart: week.addingTimeInterval(-86_400))
        defaults.set([badge.id], forKey: "badges.seen.v1")
        let badges = BadgeCenter(defaults: defaults)
        badges.check([badge], fake: false, now: week.addingTimeInterval(60))
        XCTAssertTrue(badges.showing.isEmpty && badges.againCard.isEmpty)
    }

    // MARK: Votes, one after another

    /// An answered one stays until I go on, so that I see what I said and can change it.
    func testAVoteStaysUntilIGoOn() async throws {
        await FakeMoments.undoubtedCancellation()
        let crew = try XCTUnwrap(CrewScreens.crew("circle-1", now: .now))
        var turn = VoteTurn()
        let first = try XCTUnwrap(turn.current(in: crew, now: .now))
        turn.answered.insert(VoteTurn.key(crew.id, first.id))
        XCTAssertEqual(turn.current(in: crew, now: .now)?.id, first.id)
        turn.done.insert(VoteTurn.key(crew.id, first.id))
        let second = try XCTUnwrap(turn.current(in: crew, now: .now), "the next one")
        XCTAssertNotEqual(second.id, first.id)
        turn.done.insert(VoteTurn.key(crew.id, second.id))
        XCTAssertNil(turn.current(in: crew, now: .now))
    }

    func testTheLineOnTheBoard() {
        func words(_ note: BoardNote) -> String { BoardWords.note(note, name: { _ in "Jo" }, myID: "me") }
        XCTAssertEqual(words(.perfect(memberID: "jo")), "Jo hasn’t missed one yet.")
        XCTAssertEqual(words(.perfect(memberID: "me")), "You haven’t missed one yet.")
        for note in [BoardNote.seasonWaits, .late, .alone, .endsSunday] { XCTAssertFalse(words(note).isEmpty) }
    }

    // MARK: A photo from right now, in two Crews (1, 5)

    private func freshPhoto() async throws -> StoryPhoto {
        await FakeMoments.photoInBothCrews()
        return try XCTUnwrap(CrewScreens.photos(CrewScreens.crews(now: .now)).first { $0.memberID == "jo" && $0.photoID.hasPrefix("fresh") })
    }

    func testAFreshPhotoHasNoClassYetButIsVerified() async throws {
        let photo = try await freshPhoto()
        XCTAssertNil(CrewScreens.className(photo))
        XCTAssertEqual(CrewScreens.label(photo), "In class")
        XCTAssertTrue(CrewScreens.isVerified(photo))
    }

    func testEachCrewKeepsItsOwnConversation() async throws {
        let photo = try await freshPhoto()
        XCTAssertEqual(CrewScreens.crewsWith(photo).map(\.groupID), ["circle-1", "circle-2"])
        let first = try XCTUnwrap(CrewScreens.current(photo, in: "circle-1"))
        let second = try XCTUnwrap(CrewScreens.current(photo, in: "circle-2"))
        XCTAssertEqual(CrewScreens.entry(first)?.messageCount, 0)
        XCTAssertEqual(CrewScreens.entry(second)?.messageCount, 1)
        XCTAssertEqual(CrewScreens.mostReactedCopy(photo).photo.crewID, "circle-2")

        let refused = await social.comment("in the first Crew only", on: first.item.id, in: first.crewID)
        XCTAssertNil(refused)
        try await until { CrewScreens.current(photo, in: "circle-1").flatMap { CrewScreens.entry($0) }?.messageCount == 1 }
        XCTAssertEqual(CrewScreens.current(photo, in: "circle-2").flatMap { CrewScreens.entry($0) }?.messageCount, 1)
    }

    /// Opened from the first Crew, switched to the second, and then it's gone there: never the first one's
    /// copy under the second one's name, or a comment would go to the wrong Crew.
    func testAPhotoGoneFromACrewIsNotAnotherCrewsCopy() async throws {
        let photo = try await freshPhoto()
        let opened = try XCTUnwrap(StoryPhoto(crewID: "circle-1", item: photo.item))
        XCTAssertEqual(CrewScreens.current(opened, in: "circle-2")?.crewID, "circle-2")
        await social.changeFakeCrew("circle-2") { crew in crew.posts.removeAll { $0.memberID == "jo" } }
        XCTAssertNil(CrewScreens.current(opened, in: "circle-2"))
        XCTAssertEqual(CrewScreens.current(opened, in: "circle-1")?.crewID, "circle-1")
    }

    func testPickingOneCrewStillKnowsTheOtherOne() async throws {
        let photo = try await freshPhoto()
        let all = CrewScreens.crews(now: .now)
        let picked = CrewScreens.photos(all.filter { $0.id == "circle-2" }, among: all)
        let same = try XCTUnwrap(picked.first { $0.id == photo.id })
        XCTAssertEqual(same.crewID, "circle-2")
        XCTAssertEqual(CrewScreens.crewsWith(same).count, 2)
    }

    // MARK: Cancelled in every Crew (10, 12)

    func testACancellationReachesEveryCrewAlsoAheadOfTime() async throws {
        let start = Date.now.addingTimeInterval(20 * 3600)
        let request = CancellationRequest(sessionID: "bio-alex:ahead", classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                                          scheduledEnd: start.addingTimeInterval(3000), note: "Prof emailed")
        XCTAssertTrue(PostCancellationView.canPost(request, now: .now))
        let problem = await social.postCancellationEverywhere(request)
        XCTAssertNil(problem)
        try await until { ["circle-1", "circle-2"].allSatisfy { id in
            self.social.crewSnapshots[id]?.cancellations.contains { $0.sessionID == request.sessionID && $0.posterID == "alex" } == true
        } }
        XCTAssertFalse(PostCancellationView.canPost(request, now: .now), "they all have it")
        try await until { CrewScreens.myCancelledClasses.contains(request.sessionID) }
        let again = await social.postCancellationEverywhere(request)
        XCTAssertNil(again, "nothing left to do is no failure")
    }

    func testACrewThatRefusesIsNamed() async throws {
        // I'm not in the second Crew any more, but this phone doesn't know yet.
        await social.changeFakeCrew("circle-2") { $0.removeMember("alex") }
        let start = Date.now.addingTimeInterval(3600)
        let request = CancellationRequest(sessionID: "bio-alex:1", classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                                          scheduledEnd: start.addingTimeInterval(3000))
        let problem = await social.postCancellationEverywhere(request)
        let text = try XCTUnwrap(problem)
        XCTAssertTrue(text.hasPrefix("Posted to Front Row Club. Not posted to Lab Rats: "), text)
    }

    // MARK: The camera comes first (6)

    func testACameraRequestClosesEverythingFirst() async throws {
        var log: [String] = []
        let router = PhotoRouter(closeScreens: { log.append("close") })
        await router.present(occurrenceID: "bio:1")
        XCTAssertEqual(log, ["close"])
        XCTAssertEqual(router.cameraRequest?.occurrenceID, "bio:1")
        let open = router.cameraRequest
        await router.present(occurrenceID: "bio:1")
        XCTAssertEqual(router.cameraRequest, open, "it may hold a photo waiting to be posted")
        XCTAssertEqual(log, ["close"])
        await router.present(occurrenceID: "chem:1")
        XCTAssertEqual(router.cameraRequest?.occurrenceID, "chem:1")
    }

    /// Something open over something open over the app, each from its own view's state.
    private struct Nested: View {
        var states: (Bool, Bool) -> Void
        @State private var cover = false
        @State private var sheet = false

        var body: some View {
            Color.clear
                .fullScreenCover(isPresented: $cover) {
                    Color.black.sheet(isPresented: $sheet) { Text("Sheet") }.task { sheet = true }
                }
                .task { cover = true }
                .onChange(of: [cover, sheet], initial: true) { _, now in states(now[0], now[1]) }
        }
    }

    private func show<Root: View>(_ root: Root) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        return window
    }

    func testClosingReachesNestedScreensAndTheirState() async throws {
        var now = (cover: false, sheet: false)
        let window = try show(Nested { now = ($0, $1) })
        defer { window.isHidden = true; window.rootViewController = nil }
        try await until { window.rootViewController?.presentedViewController?.presentedViewController != nil }
        await ScreenCloser.closeAll()
        XCTAssertNil(window.rootViewController?.presentedViewController)
        try await until { !now.cover }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(window.rootViewController?.presentedViewController, "nothing comes back by itself")
    }

    func testTheReminderOpensTheCameraOverStories() async throws {
        // Or a new badge opens over the tabs after a moment (stage 8).
        let badges = AppDataModel.shared.stats?.badges.map(\.id) ?? []
        UserDefaults.standard.set(badges, forKey: BadgeCenter.key(fake: true))
        let window = try show(MainTabView().cameraRouting().tendanceTheme())
        defer {
            UserDefaults.standard.removeObject(forKey: BadgeCenter.key(fake: true))
            window.isHidden = true
            window.rootViewController = nil
        }
        TabRouter.shared.openStories()
        try await until { Swiping.shared.landed != nil && Swiping.shared.landed == TabRouter.shared.stories?.id }
        PhotoRouter.shared.openCamera(occurrenceID: "bio:20260115")
        try await until { PhotoRouter.shared.cameraRequest != nil }
        XCTAssertNil(TabRouter.shared.stories)
        try await until { window.rootViewController?.presentedViewController != nil }
        XCTAssertNil(Swiping.shared.landed)
        await ScreenCloser.closeAll()
        PhotoRouter.shared.cameraRequest = nil
    }

    // MARK: Work done once (17, 18)

    func testBoardsAreMadeOnceNotOnEveryRedraw() async throws {
        let now = Date()
        _ = CrewScreens.crews(now: now)
        let made = CrewScreens.boardsMade
        for i in 0..<20 { _ = CrewScreens.crews(now: now.addingTimeInterval(Double(i))) }
        XCTAssertEqual(CrewScreens.boardsMade, made)
        let photo = try XCTUnwrap(CrewScreens.crews(now: now)[1].photos.first)
        let refused = await social.comment("nice", on: photo.item.id, in: photo.crewID)
        XCTAssertNil(refused)
        try await until { CrewScreens.entry(photo)?.threads.contains { $0.comment.text == "nice" } == true }
        _ = CrewScreens.crews(now: now)
        XCTAssertEqual(CrewScreens.boardsMade, made, "a comment changes no board")
        await FakeMoments.photoInBothCrews()
        XCTAssertTrue(CrewScreens.crews(now: .now).allSatisfy { $0.photos.contains { $0.photoID.hasPrefix("fresh") } })
        XCTAssertGreaterThan(CrewScreens.boardsMade, made)
    }

    func testMyNumbersAreNotWorkedOutAgainEveryMinute() throws {
        let now = Date(), calendar = Calendar.current
        let crew = try XCTUnwrap(CrewScreens.crew("circle-1", now: now))
        let first = MeStats.make(memberID: "alex", crew: crew, now: now, calendar: calendar)
        let made = MeStats.made
        XCTAssertEqual(MeStats.make(memberID: "alex", crew: crew, now: now.addingTimeInterval(1), calendar: calendar), first)
        XCTAssertEqual(MeStats.made, made)
    }

    func testMemoForgetsByKeyAndByTime() {
        let memo = Memo<Int, String>()
        let start = Date(timeIntervalSince1970: 0)
        func value(_ key: Int, at seconds: TimeInterval) -> String {
            memo.value("a", key: key, now: start.addingTimeInterval(seconds), until: { start.addingTimeInterval(seconds + 10) }) { "\(key)@\(Int(seconds))" }
        }
        XCTAssertEqual(value(1, at: 0), "1@0")
        XCTAssertEqual(value(1, at: 9), "1@0")
        XCTAssertEqual(value(1, at: 10), "1@10", "its time was over")
        XCTAssertEqual(value(2, at: 11), "2@11")
        XCTAssertEqual(value(2, at: 5), "2@5", "the clock was set back")
        XCTAssertEqual(memo.made, 4)
        // I land in another time zone: the week starts at another moment, so every board does too.
        let travels = Memo<Int, String>()
        for (zone, made) in [("Europe/Amsterdam", 1), ("Europe/Amsterdam", 1), ("America/New_York", 2)] {
            _ = travels.value("a", key: 1, zone: TimeZone(identifier: zone)!, now: start, until: { start.addingTimeInterval(10) }) { zone }
            XCTAssertEqual(travels.made, made, zone)
        }
    }

    func testAConversationIsHeldOnceUntilStoriesClose() async throws {
        var started: [String] = [], ended: [String] = []
        let holder = ConversationHolder { id in
            started.append(id)
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
            ended.append(id)
        }
        for id in ["a", "b", "a", nil, "b", "a"] { holder.hold(id) }
        try await until { started.count == 2 }
        XCTAssertEqual(started.sorted(), ["a", "b"])
        XCTAssertTrue(ended.isEmpty)
        holder.releaseAll()
        try await until { ended.count == 2 }
    }

    // MARK: Text on photos (9)

    /// Everywhere behind the text, on a pure white photo.
    func testTheFilmBehindTextIsDarkEnough() {
        for (height, fade) in [(110.0, 110.0), (95, 160), (400, 110), (17, 30), (24, 24)] {
            let share = fade / (height + fade)
            for i in 0...20 {
                let at = share + (1 - share) * Double(i) / 20
                let film = PhotoScrim.alpha(at: at, fade: share)
                XCTAssertGreaterThanOrEqual(PhotoContrast.ratio(textOpacity: PhotoContrast.softText, scrim: film), 4.5, "at \(at) of \(height)")
            }
            XCTAssertEqual(PhotoScrim.alpha(at: 0, fade: share), 0, "it fades out")
        }
        // The big apricot number on the Board: large text needs 3:1. Apricot's brightness is 0.47.
        let film = PhotoScrim.alpha(at: 0.5, fade: 0.5, strength: 0.62, atEdge: 0.92)
        let ground = pow((0.38 + 0.055) / 1.055, 2.4)
        XCTAssertGreaterThanOrEqual(film, 0.62 - 0.0001)
        XCTAssertGreaterThanOrEqual((0.47 + 0.05) / (ground + 0.05), 3)
    }

    // MARK: My photos (7)

    func testTheViewerHasEveryPhoto() {
        let now = Date()
        func item(_ id: String, _ mark: ClassMark, _ photos: [String]) -> CalendarClass {
            CalendarClass(id: id, classID: "c", label: "BIO", start: now, end: now, mark: mark, photoID: mark == .photo ? photos.first : nil, photoIDs: photos)
        }
        let request = PhotoViewerRequest(classes: [item("a", .photo, ["1", "2"]), item("b", .off, ["3"]), item("c", .went, [])])
        XCTAssertEqual(request.pages.map(\.photoID), ["1", "2", "3"])
        XCTAssertEqual(Set(request.pages.map(\.id)).count, 3)
    }

    func testPhotosAreDecodedFromDisk() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let big = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1200)).image { $0.fill(CGRect(x: 0, y: 0, width: 900, height: 1200)) }
        try XCTUnwrap(big.jpegData(compressionQuality: 0.5)).write(to: url)
        let small = await PhotoFiles.image(at: url, maxPixels: 480)
        XCTAssertEqual(small?.size.height, 480)
        let whole = await PhotoFiles.image(at: url)
        XCTAssertNotNil(whole)
        let missing = await PhotoFiles.image(at: url.appendingPathExtension("gone"))
        XCTAssertNil(missing)
    }

    func testACrewsPicturesAreDecodedNoLargerThanTheAppSendsThem() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        func jpeg(_ width: Int, _ height: Int) throws -> Data {
            let size = CGSize(width: width, height: height)
            return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image { $0.fill(CGRect(origin: .zero, size: size)) }
                .jpegData(compressionQuality: 0.1))
        }
        let large = await PhotoFiles.decoded(try jpeg(1500, 3000))
        XCTAssertEqual(large?.size, CGSize(width: 540, height: 1080))
        let usual = await PhotoFiles.decoded(try jpeg(810, 1080))
        XCTAssertEqual(usual?.size, CGSize(width: 810, height: 1080))
        let broken = await PhotoFiles.decoded(Data("no picture".utf8))
        XCTAssertNil(broken)

        let picture = try jpeg(1000, 1000)
        XCTAssertTrue(ProfilePicture.isAcceptable(picture))
        let cache = ProfilePictureCache()
        XCTAssertEqual(cache.image(for: "ben", data: picture)?.size, CGSize(width: 320, height: 320))
        XCTAssertEqual(cache.image(for: "jo", data: try jpeg(160, 160))?.size, CGSize(width: 160, height: 160))
    }
}
