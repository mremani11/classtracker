import XCTest
import SwiftUI
import SwiftData
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Every stage 4 screen drawn for real at 402 × 874 pt with fake data, in light and dark: it must show
/// something. GitHub keeps the pictures (`rendered-screens` of the unit test job), to compare them with
/// `docs/design/screens`.
@MainActor
final class ScreenRenderTests: XCTestCase {
    /// TEST_RUNNER_SHOTS_FOLDER in .github/workflows/build.yml; nil: they aren't kept.
    private static let shotsFolder = ProcessInfo.processInfo.environment["SHOTS_FOLDER"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
    private static let size = CGSize(width: 402, height: 874)

    private var router: TabRouter { TabRouter.shared }

    override func setUp() async throws {
        DataFlags.useFakeData = true
        try await load(crews: 2)
    }

    override func tearDown() async throws {
        for key in [DataFlags.useFakeDataKey, DataFlags.fakeCrewCountKey, FakePreview.homeKey, FakePreview.unsureKey,
                    FakePreview.oldClassKey, FakePreview.whitePhotosKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        SocialModel.shared.restartFakeCrews()
        router.select(.home)
        SeenPhotosStore.shared.forgetAll()
        SyncProvider.shared.selectFake("circle-1")
    }

    private func load(crews: Int) async throws {
        DataFlags.fakeCrewCount = crews
        AppDataModel.shared.reload()
        for _ in 0..<50 where SocialModel.shared.me == nil || SocialModel.shared.crewSnapshots.count != crews {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(SocialModel.shared.crewSnapshots.count, crews)
    }

    private func turnOn(_ key: String) { UserDefaults.standard.set(true, forKey: key) }

    private func preview(_ home: FakePreview.Home) { UserDefaults.standard.set(home.rawValue, forKey: FakePreview.homeKey) }

    // MARK: Screens

    func testHome() throws {
        preview(.automatic)
        try shoot("home") { MainTabView() }
        preview(.newPhoto)
        router.pick("circle-2")
        try shoot("home-lab-rats") { MainTabView() }
        router.pick("circle-1")
        for state in [FakePreview.Home.newPhoto, .caughtUp, .recap] {
            preview(state)
            try shoot("home-\(state.rawValue)", dark: true, light: false) { MainTabView() }
        }
    }

    func testHomeWithTenCrews() async throws {
        try await load(crews: 10)
        preview(.newPhoto)
        try shoot("home-ten", dark: true, light: false) { MainTabView() }
        let crews = CrewScreens.crews(now: .now)
        try shoot("home-ten-list", dark: true, light: false) {
            CrewListSheet(crews: crews, shown: "circle-1", now: .now, pick: { _ in }, join: {}).background(Theme.bar)
        }
    }

    /// Nothing there yet (`docs/design/screens/17-first-day-*.jpg`).
    func testTheFirstDay() async throws {
        for state in [FakePreview.Home.firstClasses, .firstInvite, .firstPhoto] {
            preview(state)
            try shoot("first-day-\(state.rawValue)") { MainTabView() }
        }
        preview(.firstClasses)
        try shoot("first-day-large", dark: true, light: false) { MainTabView().dynamicTypeSize(.accessibility3) }
        router.select(.me)
        try shoot("first-day-me") { MainTabView() }
        router.select(.home)
        try await load(crews: 10)
        preview(.firstPhoto)
        try shoot("first-day-ten") { MainTabView() }

        // States the made-up Crews don't get to.
        let now = Date()
        func frame(_ frame: HomeFrame) -> some View {
            HomeFrameView(frame: frame, crewName: "Lab Rats", height: 440, now: now, ask: {}, openRecap: { _ in }, openPhoto: { _ in })
                .padding(16).frame(maxHeight: .infinity).background(Theme.background)
        }
        try shoot("first-day-no-crew", dark: true, light: false) { frame(.ask(button: "Join or start a Crew")) }
    }

    /// The one thing Home is for while a class is on.
    func testHomeWhileAClassIsOn() throws {
        let start = Date().addingTimeInterval(-600)
        let meeting = ClassMeeting(id: "bio#r0#d3", className: "BIO 201", placeID: "sci", weekday: 3, startMinute: 600,
                                   endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        let on = ClassOccurrence(meeting: meeting, start: start, end: start.addingTimeInterval(3000))
        try shoot("home-class-on") { HomeTab().environment(\.classOn, on) }
        try shoot("home-class-on-large", dark: true, light: false) {
            HomeTab().environment(\.classOn, on).dynamicTypeSize(.accessibility3)
        }
    }

    /// The way to the photos in the corner of the frame, beside the camera.
    func testTheWayToThePhotosOnHome() throws {
        func frame(_ button: HomePhotosButton, _ what: HomeFrame = .camera(occurrenceID: "bio", label: "BIO 201")) -> some View {
            HomeFrameView(frame: what, crewName: "Lab Rats", height: 440, now: .now, ask: {},
                          openRecap: { _ in }, openPhoto: { _ in }, photosButton: button)
                .padding(16).frame(maxHeight: .infinity).background(Theme.background)
        }
        try shoot("home-corner-new") { frame(.new(2)) }
        try shoot("home-corner-photos") { frame(.photos) }
        // No photo here, but another Crew has one.
        try shoot("home-corner-empty") { frame(.photos, .empty(words: "This week’s first photo goes here")) }
        try shoot("home-corner-large", dark: true, light: false) { frame(.new(2)).dynamicTypeSize(.accessibility3) }
    }

    func testStoriesAndComments() throws {
        try shoot("stories", dark: true, light: false) { StoriesView(request: .init()) }
        let photo = try XCTUnwrap(CrewScreens.photos(CrewScreens.crews(now: .now)).last)
        try shoot("comments") { CommentsScreen(photo: photo) }
        try shoot("stories-done", dark: true, light: false) {
            StoriesDone(crewID: "circle-1", isEmpty: false, close: {}, back: {}, watch: { _ in }, playRecap: { _ in }).background(Color.black)
        }
        try shoot("stories-empty", dark: true, light: false) { StoriesView(request: .init(crewID: "nobody's")) }
    }

    func testBoard() throws {
        router.openBoard(crewID: "circle-1")
        try shoot("board") { MainTabView() }
        router.openBoard(crewID: "circle-2")
        try shoot("board-lab-rats") { MainTabView() }
        try shoot("friend") { NavigationStack { FriendPageView(route: FriendRoute(memberID: "sam", crewID: "circle-1")) } }
    }

    func testMe() throws {
        router.select(.me)
        try shoot("me-week") { MainTabView() }
        try shoot("settings") { NavigationStack { SettingsView() } }
        try shoot("settings-more") { NavigationStack { MoreSettingsView() } }
        try shoot("season") { NavigationStack { SeasonEditorView() } }
        try shoot("buttons-off") {
            VStack(spacing: 16) {
                Button("Looks right") {}.buttonStyle(PrimaryButtonStyle())
                Button("Ask for a vote") {}.buttonStyle(PillButtonStyle(fill: InverseCard.text, text: InverseCard.fill))
                    .padding(16).background(InverseCard.fill, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .disabled(true).padding(16).frame(maxHeight: .infinity).background(Theme.background)
        }
        try shoot("timetable-unavailable") { TimetableUnavailableView() }
        try shoot("timetable-times-unreadable") { DayTimesUnreadableView() }
        try shoot("me-month") { MeTab(span: .month) }
        let now = Date(), calendar = Calendar.current
        let mine = MeCalendar.classes(in: Scoring.weekInterval(containing: now, calendar: calendar), now: now).filter { $0.mark == .photo }
        if !mine.isEmpty { try shoot("photo", dark: true, light: false) { PhotoViewer(request: PhotoViewerRequest(classes: mine)) } }
        let month = Scoring.monthInterval(containing: now, calendar: calendar)
        let classes = MeCalendar.classes(in: month, now: now)
        try shoot("month-grid") {
            MonthGrid(rows: ClassCalendar.monthGrid(month, classes: classes, calendar: calendar),
                      today: calendar.startOfDay(for: now), calendar: calendar, open: { _ in })
                .padding(16)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Theme.background)
        }
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        for mark in [ClassMark.upcoming, .off, .unsure, .photo, .went, .missed] {
            let item = CalendarClass(id: "x", classID: "bio", label: "BIO 201", start: week.end.addingTimeInterval(-3 * 86_400 + 9 * 3600),
                                     end: week.end.addingTimeInterval(-3 * 86_400 + 10 * 3600), mark: mark)
            try shoot("class-\(mark.rawValue)") {
                ClassCard(item: item, pointer: 0.9, now: week.start, close: {})
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
            }
        }
    }

    /// A class with other times from next week on: in the list, on its own screen, and as the question about it.
    func testAClassThatChangesLater() throws {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now), id = "render-bio"
        func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today)! }
        defer { ClassRoomStore.forget(id) }
        ClassRoomStore.set("SCI 101", for: id)
        let old = TimetableEntry(id: id, name: "BIO 201", weekdays: [2, 4], startMinute: 540, endMinute: 590, termStart: day(-30), termEnd: day(90))
        let container = try ModelContainer(for: TimetableClass.self, TimetablePlace.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = TimetableClass(entry: old)
        container.mainContext.insert(model)
        try container.mainContext.save()

        var found = ImportedClass(name: "BIO 201", weekdays: [2, 4], startMinute: 600, endMinute: 650, room: "LAB 2", recurrence: .weekly)
        found.id = "1"
        found.firstDay = CalendarDay(day(10), calendar: calendar)
        let result = TimetableImportResult(classes: [found])
        let question = NavigationStack { ImportCheckView(result: result, onDone: {}) }.modelContainer(container)
        try shoot("import-changes-later") { question }
        try shoot("import-changes-later-large", dark: false) { question.environment(\.dynamicTypeSize, .accessibility3) }

        var review = ImportReview(result: result, existing: [old])
        XCTAssertNotNil(review.timelines(review.items[0]))
        review.change("1") { $0.decision = .replace }
        _ = try ImportSaver.save(try XCTUnwrap(review.plan()), in: container.mainContext, push: { _ in })
        // Imported once more: the class stops before its new times start.
        var stops = ImportedClass(name: "BIO 201", weekdays: [2, 4], startMinute: 540, endMinute: 590, recurrence: .weekly)
        stops.id = "2"
        (stops.firstDay, stops.lastDay) = (CalendarDay(today, calendar: calendar), CalendarDay(day(8), calendar: calendar))
        let shorter = TimetableImportResult(classes: [stops], lookedAt: CalendarDay(today, calendar: calendar)...CalendarDay(day(60), calendar: calendar))
        let second = NavigationStack { ImportCheckView(result: shorter, onDone: {}) }.modelContainer(container)
        try shoot("import-stops-before-change") { second }
        try shoot("import-stops-before-change-large", dark: false) { second.environment(\.dynamicTypeSize, .accessibility3) }

        let text = ClassNowText(model.entry) { _ in nil }
        XCTAssertEqual(text.place, "SCI 101")
        XCTAssertEqual(text.coming.count, 1)
        let list = List {
            Section("Classes") {
                ClassRow(entry: text.now, index: 0, place: text.place, coming: text.coming, off: [])
                ClassRow(entry: old, index: 1, place: "SCI 101", off: [])
            }
            .cardRows()
        }
        .themedList()
        try shoot("timetable-changes-later") { list }
        try shoot("timetable-changes-later-large", dark: false) { list.environment(\.dynamicTypeSize, .accessibility3) }
        let editor = NavigationStack { ClassEditorView(existing: model) }.modelContainer(container)
        try shoot("class-changes-later") { editor }
        try shoot("class-changes-later-large", dark: false) { editor.environment(\.dynamicTypeSize, .accessibility3) }
    }

    /// The check after an import: nothing unsure, and a lab that was on the calendar twice this month.
    func testTheCheckAfterAnImport() throws {
        let calendar = Calendar.current, today = CalendarDay(.now, calendar: calendar)
        func day(_ n: Int) -> CalendarDay { CalendarDay(year: today.year, month: today.month, day: n) }
        let far = CalendarDay(try XCTUnwrap(calendar.date(byAdding: .day, value: 90, to: .now)), calendar: calendar)
        var bio = ImportedClass(id: "1", name: "BIO 201", weekdays: [2, 4], startMinute: 540, endMinute: 590)
        (bio.firstDay, bio.lastDay) = (today, far)
        // The 8th and the 22nd are on the same weekday in every month.
        let weekday = try XCTUnwrap(day(8).weekday(in: calendar))
        var lab = ImportedClass(id: "2", name: "CHEM 110 Lab", weekdays: [weekday], startMinute: 870, endMinute: 980, recurrence: nil)
        (lab.seenDays, lab.firstDay, lab.lastDay) = ([day(8), day(22)], day(8), far)

        let sure = TimetableImportResult(classes: [bio], lookedAt: day(1)...far)
        let asks = TimetableImportResult(classes: [bio, lab], lookedAt: day(1)...far)
        XCTAssertEqual(ImportReview(result: sure, existing: []).questions, [])
        let review = ImportReview(result: asks, existing: [])
        XCTAssertEqual(review.questions.first, .howOften("2"))
        let found = try XCTUnwrap(review.item("2"))
        XCTAssertEqual(review.howOftenDoubt(found), .thisMonth(times: 2))

        let container = try ModelContainer(for: TimetableClass.self, TimetablePlace.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        for (name, result) in [("import-check-sure", sure), ("import-check-question", asks)] {
            let page = NavigationStack { ImportCheckView(result: result, onDone: {}) }.modelContainer(container)
            try shoot(name) { page }
            try shoot(name + "-large", dark: false) { page.environment(\.dynamicTypeSize, .accessibility3) }
        }
    }

    /// The joining screens, up to the largest text.
    func testJoining() async throws {
        for flow in try await JoinFlowModelTests.everyScreen() {
            let name = "join-\(flow.flow.step.rawValue)"
            try shoot(name) { JoinFlowView(model: flow, onDone: {}) }
            try shoot(name + "-large", dark: false) { JoinFlowView(model: flow, onDone: {}).environment(\.dynamicTypeSize, .accessibility5) }
        }
    }

    /// After the first photo was sent.
    func testTheQuestionAboutAlerts() throws {
        try shoot("alerts-question") { RemindersPage {}.tendanceTheme() }
        try shoot("alerts-question-large", dark: false) { RemindersPage {}.tendanceTheme().environment(\.dynamicTypeSize, .accessibility5) }
    }

    /// The server's setup is off: what it says, and the way to try again.
    func testJoiningWithTheSetupOff() async throws {
        let off = try await JoinFlowModelTests.setupOff()
        try await shootLoaded("join-setup-off") { JoinFlowView(model: off, onDone: {}) }
        try await shootLoaded("join-setup-off-large", light: false) {
            JoinFlowView(model: off, onDone: {}).environment(\.dynamicTypeSize, .accessibility5)
        }
    }

    // MARK: Real life

    /// Last week's photos under the recap: only the first fake Crew has them.
    func testRecapOnTopWithPhotos() throws {
        router.openBoard(crewID: "circle-1")
        router.select(.home)
        preview(.recap)
        try shoot("home-recap") { MainTabView() }
    }

    /// Jo posts to both Crews during class: no class name yet, and two conversations.
    func testAPhotoFromRightNowInTwoCrews() async throws {
        await FakeMoments.photoInBothCrews()
        preview(.newPhoto)
        try shoot("home-fresh") { MainTabView() }
        await FakeMoments.photoInBothCrews(caption: nil)
        try shoot("home-fresh-no-caption", dark: true, light: false) { MainTabView() }
        await FakeMoments.photoInBothCrews()
        let photo = try XCTUnwrap(CrewScreens.photos(CrewScreens.crews(now: .now)).first { $0.memberID == "jo" })
        try shoot("stories-fresh", dark: true, light: false) { StoriesView(request: .init(start: .photo(photo.id))) }
        try shoot("comments-two-crews") { CommentsScreen(photo: photo, in: "circle-2") }
        try shoot("comments-two-crews-empty", dark: true, light: false) { CommentsScreen(photo: photo, in: "circle-1") }
    }

    func testTypingACommentAndAfter() async throws {
        let photo = try XCTUnwrap(CrewScreens.photos(CrewScreens.crews(now: .now)).first { $0.crewID == "circle-2" && $0.memberID == "jo" })
        try shoot("comments-typing") { CommentsScreen(photo: photo, draft: "saving me a seat tomorrow right?") }
        let refused = await SocialModel.shared.comment("saving me a seat tomorrow right?", on: photo.item.id, in: photo.crewID)
        XCTAssertNil(refused)
        for _ in 0..<50 where !(CrewScreens.entry(photo)?.comments.contains { $0.authorID == "alex" } ?? false) {
            try await Task.sleep(for: .milliseconds(20))
        }
        try shoot("comments-done") { CommentsScreen(photo: photo) }
    }

    func testVoteCards() async throws {
        await FakeMoments.undoubtedCancellation()
        let crew = try XCTUnwrap(CrewScreens.crew("circle-1", now: .now))
        let cancellations = try XCTUnwrap(crew.snapshot?.cancellations)
        let doubted = try XCTUnwrap(cancellations.first { $0.challenge != nil })
        let open = try XCTUnwrap(cancellations.first { $0.challenge == nil })
        try shoot("vote-cards") {
            VStack(spacing: 16) {
                VoteCard(cancellation: doubted, crew: crew, now: .now, answered: .constant(false))
                VoteCard(cancellation: doubted, crew: crew, now: .now, answered: .constant(true))
                VoteCard(cancellation: open, crew: crew, now: .now, answered: .constant(false), asking: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        }
    }

    /// White text on the brightest photo there is.
    func testWhitePhotos() throws {
        turnOn(FakePreview.whitePhotosKey)
        preview(.newPhoto)
        try shoot("white-home") { MainTabView() }
        try shoot("white-stories", dark: true, light: false) { StoriesView(request: .init()) }
        let photo = try XCTUnwrap(CrewScreens.photos(CrewScreens.crews(now: .now)).last)
        try shoot("white-comments", dark: true, light: false) { CommentsScreen(photo: photo) }
        router.select(.me)
        try shoot("white-me", dark: true, light: false) { MainTabView() }
        try shoot("white-month", dark: true, light: false) { MeTab(span: .month) }
        let mine = MeCalendar.classes(in: Scoring.weekInterval(containing: .now, calendar: .current), now: .now).filter { !$0.photoIDs.isEmpty }
        if !mine.isEmpty { try shoot("white-photo", dark: true, light: false) { PhotoViewer(request: PhotoViewerRequest(classes: mine)) } }
    }

    func testClassesThatDontCount() throws {
        turnOn(FakePreview.oldClassKey)
        router.select(.me)
        try shoot("me-class-without-result") { MainTabView() }
        let now = Date()
        func item(_ mark: ClassMark, cancelled: Bool = false, photos: [String] = [], hours: Double) -> CalendarClass {
            let start = now.addingTimeInterval(hours * 3600)
            return CalendarClass(id: "x\(hours)", classID: "bio", label: "BIO 201", start: start, end: start.addingTimeInterval(3000), mark: mark,
                                 photoIDs: photos, isCancelled: cancelled)
        }
        try shoot("class-notes") {
            VStack(spacing: 28) {
                ClassCard(item: item(.off, cancelled: true, hours: 20), now: now, close: {})
                ClassCard(item: item(.off, cancelled: true, photos: ["a", "b"], hours: -20), now: now, close: {})
                ClassCard(item: item(.off, photos: ["a"], hours: 20), now: now, close: {})
                ClassCard(item: item(.noResult, hours: -40), now: now, close: {})
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        }
        // Five and seven next to each other: no name touches its border or is broken in the middle of a word.
        try shoot("square-names") {
            VStack(spacing: 28) {
                ForEach([5, 7], id: \.self) { columns in
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(["Calculus II", "Chemistry", "Psychology", "CHEM", "Intro to Law", "MATH", "BIO"].prefix(columns), id: \.self) {
                            CalendarSquare(state: $0 == "CHEM" ? .notOnThisWeek : .upcoming, className: $0)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxHeight: .infinity)
            .background(Theme.background)
        }
        try shoot("class-question") { ClassQuestionView(occurrenceID: "x", example: item(.unsure, hours: -2)) }
        try shoot("break") { NavigationStack { BreakView() } }
        try shoot("cancel-sheet") {
            PostCancellationView(request: CancellationRequest(sessionID: "x", classID: "bio", classLabel: "BIO 201", scheduledStart: now.addingTimeInterval(72_000),
                                                              scheduledEnd: now.addingTimeInterval(75_000)))
        }
    }

    func testAFriendsNoteAndACrewOfOne() async throws {
        await FakeMoments.noteAndChange()
        try shoot("friend-note") { NavigationStack { FriendPageView(route: FriendRoute(memberID: "sam", crewID: "circle-1")) } }
        await FakeMoments.aloneInSecondCrew()
        router.pick("circle-2")
        try shoot("home-alone") { MainTabView() }
        router.openBoard(crewID: "circle-2")
        try shoot("board-alone", dark: true, light: false) { MainTabView() }
        let crews = CrewScreens.crews(now: .now)
        try shoot("list-alone", dark: true, light: false) {
            CrewListSheet(crews: crews, shown: "circle-1", now: .now, pick: { _ in }, join: {}).background(Theme.bar)
        }
    }

    /// A badge without a place goes to the corner, where the selfie is: just below it. And on my own photo.
    func testBadgesOnPhotos() async throws {
        var found: StoryPhoto?
        for photo in CrewScreens.crew("circle-2", now: .now)?.photos ?? [] where found == nil && photo.memberID != "alex" {
            if await SocialModel.shared.selfie(photo.photoID, in: "circle-2") != nil { found = photo }
        }
        let photo = try XCTUnwrap(found, "a friend's photo with a selfie")
        await SocialModel.shared.changeFakeCrew("circle-2") { crew in
            for i in crew.posts.indices { crew.posts[i].badge = nil }
            guard let i = crew.posts.firstIndex(where: { $0.id == photo.item.id }) else { return }
            crew.posts[i].badge = .earlyBird
            crew.posts[i].badgePosition = nil
        }
        // The one on top of Home.
        for other in CrewScreens.crew("circle-2", now: .now)?.photos ?? [] where other.id != photo.id { SeenPhotosStore.shared.mark(other.id) }
        preview(.newPhoto)
        router.pick("circle-2")
        try await shootLoaded("home-badge") { MainTabView() }
        try await shootLoaded("stories-badge", light: false) { StoriesView(request: .init(crewID: "circle-2", start: .photo(photo.id))) }
        let badged = try XCTUnwrap(CrewScreens.current(photo, in: "circle-2"))
        XCTAssertEqual(badged.item.badge, .earlyBird)
        try await shootLoaded("comments-badge") { CommentsScreen(photo: badged) }

        let mine = MeCalendar.classes(in: Scoring.weekInterval(containing: .now, calendar: .current), now: .now).last { $0.mark == .photo }
        guard let mine, let post = CrewScreens.photos(CrewScreens.crews(now: .now)).first(where: { $0.photoID == mine.photoID }) else { return }
        let problem = await SocialModel.shared.setPostBadge(.perfectWeek, at: BadgePosition(x: 0.3, y: 0.4), on: post.item.id, in: post.crewID)
        XCTAssertNil(problem)
        try await shootLoaded("photo-badge", light: false) { PhotoViewer(request: PhotoViewerRequest(classes: [mine])) }
    }

    /// My own photo in Stories, with the bin; then deleted, with one Crew that can't be reached at first.
    func testDeletingMyPhoto() async throws {
        let social = SocialModel.shared
        func newest() -> StoryPhoto? {
            CrewScreens.photos(CrewScreens.crews(now: .now)).first { $0.memberID == CrewScreens.myID && $0.crewID == "circle-1" }
        }
        guard let item = newest()?.item else { return }   // Monday morning
        // The same photo in the other Crew.
        let copy = FeedItem(id: FeedItem.photoID("mine-in-2"), memberID: item.memberID, createdAt: item.createdAt,
                            kind: .photo(photoID: "mine-in-2", sessionID: nil, caption: "hi"))
        await social.changeFakeCrew("circle-2") { _ = try? $0.addPost(copy) }
        let photo = try XCTUnwrap(newest())
        XCTAssertEqual(photo.copies.count, 2)
        try shoot("stories-mine", light: false) { StoriesView(request: .init(crewID: nil, start: .photo(photo.id))) }
        let asked = try XCTUnwrap(social.photoToDelete(story: photo))
        XCTAssertEqual(asked.copies.count, photo.copies.count)
        XCTAssertTrue(asked.message.contains("your own copy stays"))

        let last = try XCTUnwrap(asked.copies.last)
        social.unreachableFakeCrews = [last.crewID: 0.05]
        let problem = await social.deletePhoto(asked.copies)
        XCTAssertTrue(problem?.contains("Not deleted from \(CrewScreens.crewName(last.crewID))") ?? false, problem ?? "no problem")
        social.unreachableFakeCrews = [:]
        func now() -> StoryPhoto? { photo.kept(in: CrewScreens.postIDs) }
        for _ in 0..<100 where now()?.copies.count != 1 { try await Task.sleep(for: .milliseconds(20)) }
        let left = try XCTUnwrap(now())
        XCTAssertEqual(left.copies.map(\.crewID), [last.crewID], "still where it failed")

        let again = await social.deletePhoto(try XCTUnwrap(social.photoToDelete(story: left)).copies)
        XCTAssertNil(again)
        for _ in 0..<100 where now() != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(now())
        XCTAssertFalse(CrewScreens.photos(CrewScreens.crews(now: .now)).contains { $0.id == photo.id })
    }

    /// Cancelled in one Crew, and the other one hasn't got it.
    func testAPartlyFailedCancellation() async throws {
        let start = Date.now.addingTimeInterval(20 * 3600)
        var request = CancellationRequest(sessionID: "bio-alex:partly", classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                                          scheduledEnd: start.addingTimeInterval(3000))
        request.note = "Prof emailed"
        SocialModel.shared.unreachableFakeCrews = ["circle-2": 0.1]
        _ = await SocialModel.shared.postCancellationEverywhere(request)
        for _ in 0..<50 where PostCancellationView.crewsWithout(request).count != 1 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(PostCancellationView.crewsWithout(request), ["Lab Rats"])
        try shoot("class-cancelled-partly") {
            ClassCard(item: CalendarClass(id: request.sessionID, classID: "bio", label: "BIO 201", start: start, end: start.addingTimeInterval(3000),
                                          mark: .off, isCancelled: true), now: .now, close: {})
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
        }
        try shoot("cancel-sheet-partly") { PostCancellationView(request: request) }
    }

    /// The largest text size there is.
    func testLargestText() throws {
        for tab in [TabRouter.Tab.home, .board, .me] {
            router.select(tab)
            try shoot("largest-\(tab)", dark: true, light: false) { MainTabView().dynamicTypeSize(.accessibility5) }
            try assertClearsTheBar("largest-bottom-\(tab)", above: FloatingTabBar.contentClearance(.accessibility5)) { MainTabView().dynamicTypeSize(.accessibility5) }
        }
        preview(.newPhoto)
        router.select(.home)
        try shoot("largest-home-photo", dark: true, light: false) { MainTabView().dynamicTypeSize(.accessibility5) }
        try shoot("largest-stories", dark: true, light: false) { StoriesView(request: .init()).dynamicTypeSize(.accessibility5) }
        let photo = try XCTUnwrap(CrewScreens.photos(CrewScreens.crews(now: .now)).last)
        try shoot("largest-comments", dark: true, light: false) { CommentsScreen(photo: photo).dynamicTypeSize(.accessibility5) }
        try shoot("largest-settings", dark: true, light: false) { NavigationStack { SettingsView() }.dynamicTypeSize(.accessibility5) }
        try shoot("largest-settings-more", dark: true, light: false) { NavigationStack { MoreSettingsView() }.dynamicTypeSize(.accessibility5) }
    }

    /// The page is exactly as wide as the screen: nothing in it pushes past the margins.
    func testMeIsNoWiderThanTheScreen() throws {
        router.select(.me)
        var widths: [CGFloat] = []
        _ = draw(MainTabView(), style: .dark) { window in
            widths = Self.scrollViews(in: window).filter { $0.window != nil && $0.frame.height > 500 }.map(\.contentSize.width)
        }
        XCTAssertFalse(widths.isEmpty)
        for width in widths { XCTAssertLessThanOrEqual(width, Self.size.width) }
    }

    func testSnapButtonAndLargestText() throws {
        // Both grow with the text, and stop together.
        XCTAssertEqual(FloatingTabBar.height(), 66)
        XCTAssertGreaterThan(FloatingTabBar.height(.accessibility2), 70)
        XCTAssertEqual(FloatingTabBar.height(.accessibility5), FloatingTabBar.height(.accessibility2))
        XCTAssertEqual(SnapButton.height(), 52)
        XCTAssertEqual(SnapButton.height(.accessibility5), SnapButton.height(.accessibility2))
        try shoot("snap") {
            SnapButton(className: "BIO 201", action: {}).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background)
        }
        for tab in [TabRouter.Tab.home, .board, .me] {
            router.select(tab)
            try shoot("large-\(tab)", dark: true, light: false) { MainTabView().dynamicTypeSize(.accessibility3) }
        }
    }

    // MARK: The floating tab bar

    /// The last row of every tab scrolls clear of the bar.
    func testEveryTabScrollsClearOfTheTabBar() throws {
        for tab in [TabRouter.Tab.home, .board, .me] {
            router.select(tab)
            try assertClearsTheBar("bottom-\(tab)") { MainTabView() }
        }
    }

    /// With the finger half way: the pages, the bar's highlight between two icons, and the photos on their way
    /// down over Home.
    func testHalfWay() throws {
        preview(.newPhoto)
        let swiping = Swiping.shared
        defer { swiping.reset() }
        func drag(_ way: CGPoint, _ finger: CGPoint) {
            swiping.reset()
            XCTAssertTrue(swiping.begin(PanStart(way: way, touched: nil, point: .zero, window: nil)))
            swiping.move(finger)
        }
        let left = CGPoint(x: -10, y: 0)
        func shootDrag(_ name: String, _ way: CGPoint, _ finger: CGPoint) throws {
            let image = draw(MainTabView(), style: .dark, wait: 0.9) { _ in drag(way, finger) }
            XCTAssertGreaterThan(Self.distinctColors(image), 4, "\(name) is blank")
            try keep(image, as: name)
            swiping.reset()
        }
        router.select(.home)
        try shootDrag("half-home-crew", left, CGPoint(x: -160, y: 0))
        router.openStories()
        try shootDrag("half-stories-down", CGPoint(x: 0, y: 10), CGPoint(x: 0, y: 300))
        router.stories = nil
        router.openBoard(crewID: "circle-1")
        try shootDrag("half-crew-me", left, CGPoint(x: -200, y: 0))
        XCTAssertEqual(router.homeCrewID, "circle-1", "a swipe never changes the Crew")
    }

    /// Typing the reason on a vote card, then swiping away: the keyboard goes, the words stay.
    func testSwipingAwayFromAFieldEndsTyping() async throws {
        await FakeMoments.undoubtedCancellation()
        let crew = try XCTUnwrap(CrewScreens.crew("circle-1", now: .now))
        let open = try XCTUnwrap(crew.snapshot?.cancellations.first { $0.challenge == nil })
        let window = show(VoteCard(cancellation: open, crew: crew, now: .now, answered: .constant(false), asking: true).padding(12), style: .dark)
        let before = window.windowScene?.keyWindow
        window.makeKeyAndVisible()
        defer {
            hide(window)
            before?.makeKey()
        }
        func fields(_ view: UIView) -> [UITextField] { ((view as? UITextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        for _ in 0..<50 where fields(window).isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let field = try XCTUnwrap(fields(window).first, "the reason's field")

        let router = TabRouter(myCrewIDs: { ["a", "b"] })
        let swiping = Swiping(router: router)
        swiping.width = 400
        func type(_ text: String) async throws {
            XCTAssertTrue(field.becomeFirstResponder())
            field.insertText(text)
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertTrue(field.isFirstResponder)
        }
        func expectDone(_ text: String, _ why: String) async throws {
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertFalse(field.isFirstResponder, why)
            XCTAssertEqual(field.text, text, why)
        }
        let toTheLeft = PanStart(way: CGPoint(x: -10, y: 0), touched: nil, point: .zero, window: nil)

        try await type("Saw")
        XCTAssertTrue(swiping.begin(toTheLeft))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(field.isFirstResponder, "nothing moves yet")
        swiping.move(0)
        try await expectDone("Saw", "a swipe to the next tab")
        swiping.reset()

        try await type(" him")
        router.select(.board)
        swiping.screenChanged()
        try await expectDone("Saw him", "the tab changed by a tap")

        try await type(" there")
        XCTAssertTrue(swiping.begin(toTheLeft))
        swiping.move(0)
        try await expectDone("Saw him there", "a swipe from the Board")
    }

    /// Only the tab on screen is in the window, through everything that happened on the phone where a hidden tab
    /// was still read out: the app opens, the tabs are made, one is tapped, screens open, data comes in.
    func testOnlyTheTabOnScreenIsInTheWindow() async throws {
        router.select(.home)
        // The largest text: at the normal size Home fits the screen, and there's no place in it to lose.
        let window = show(MainTabView().dynamicTypeSize(.accessibility5), style: .dark)
        defer { hide(window) }
        func navigations(_ controller: UIViewController?) -> [UINavigationController] {
            guard let controller else { return [] }
            return [controller as? UINavigationController].compactMap { $0 } + controller.children.flatMap(navigations)
        }
        func settle(_ seconds: Double = 0.4) async throws {
            AppDataModel.shared.reload()
            window.setNeedsLayout()
            window.layoutIfNeeded()
            try await Task.sleep(for: .seconds(seconds))
        }
        func page(_ what: String) throws -> UINavigationController {
            let all = navigations(window.rootViewController)
            XCTAssertEqual(all.count, 1, what)
            let one = try XCTUnwrap(all.first, what)
            XCTAssertTrue(one.view.window === window, what)
            XCTAssertEqual(one.view.convert(CGPoint.zero, to: window).x, 0, accuracy: 1, what)
            XCTAssertGreaterThan(Self.distinctColors(picture(of: window)), 4, "\(what) is blank")
            return one
        }
        try await settle(2)   // the others are made after 1.5 s
        let home = try page("home")
        let list = try XCTUnwrap(Self.scrollViews(in: home.view).first { $0.frame.height > 500 })
        list.setContentOffset(CGPoint(x: 0, y: 120), animated: false)
        try await settle()
        let furthest = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
        XCTAssertGreaterThan(furthest, 120, "Home must be long enough to scroll that far")
        XCTAssertEqual(list.contentOffset.y, 120, accuracy: 1, "scrolled, before anything else opens")

        router.select(.me)
        try await settle()
        let me = try page("me")
        XCTAssertFalse(me === home)
        XCTAssertNil(home.view.window)
        for _ in 0..<2 {
            me.pushViewController(UIHostingController(rootView: SettingsView().tendanceTheme()), animated: false)
            try await settle()
            XCTAssertTrue(try page("a screen opened from Me") === me)
        }
        router.select(.board)
        try await settle()
        let board = try page("board")
        XCTAssertNil(me.view.window)

        router.select(.home)
        try await settle()
        XCTAssertTrue(try page("home again") === home, "the same one, not a new one")
        XCTAssertEqual(list.contentOffset.y, 120, accuracy: 1, "scrolled where it was")
        XCTAssertNil(board.view.window)

        // Stories fill the screen: nothing is behind them, and their first photo has been seen.
        SeenPhotosStore.shared.forgetAll()
        router.openStories(crewID: router.homeCrewID)
        try await settle(StoryLook.enough + 1.5)
        XCTAssertEqual(SeenPhotosStore.shared.seen.count, 1, "looked at: the photo on screen is seen, no other")
        XCTAssertTrue(navigations(window.rootViewController).isEmpty, "Home behind Stories")
        XCTAssertEqual(Swiping.shared.landed, router.stories?.id)
        XCTAssertGreaterThan(Self.distinctColors(picture(of: window)), 4, "Stories are blank")
        Swiping.shared.closeStories()
        try await settle(1)
        XCTAssertNil(router.stories)
        XCTAssertTrue(try page("home after Stories") === home)
    }

    /// A tab that shows its root, pushes a list, and then has a class start (the Snap button comes up).
    private struct PushingTab: View {
        var snapStarts: Bool
        @State private var path: [Int] = []
        @State private var snap = false

        var body: some View {
            NavigationStack(path: $path) {
                ScrollView { Text("Root") }
                    .clearsTabBar()
                    .navigationDestination(for: Int.self) { _ in DebugView() }
            }
            .environment(\.tabBarClearance, MainTabView.clearance(inset: 34, snapShown: snap))
            .task {
                try? await Task.sleep(for: .milliseconds(150))
                path = [1]
                try? await Task.sleep(for: .milliseconds(700))
                snap = snapStarts
            }
        }
    }

    /// So does a screen pushed inside a tab, also when the Snap button comes up while it's open.
    func testPushedScreensScrollClearOfTheTabBar() throws {
        try assertClearsTheBar("bottom-pushed", wait: 1.6) { PushingTab(snapStarts: false) }
        try assertClearsTheBar("bottom-pushed-snap", above: FloatingTabBar.contentClearance() + SnapButton.height() + SnapButton.gap,
                               wait: 1.6) { PushingTab(snapStarts: true) }
    }

    private func assertClearsTheBar<Screen: View>(_ name: String, above: CGFloat = FloatingTabBar.contentClearance(),
                                                  wait: TimeInterval = 0.7, @ViewBuilder _ screen: () -> Screen) throws {
        var bottomInset: CGFloat?
        let image = draw(screen(), style: .dark, wait: wait) { window in
            // The page itself: the tallest scroll view on screen.
            guard let page = Self.scrollViews(in: window).filter({ $0.window != nil && $0.frame.height > 500 })
                .max(by: { $0.contentSize.height < $1.contentSize.height }) else { return }
            bottomInset = page.adjustedContentInset.bottom
            let end = page.contentSize.height + page.adjustedContentInset.bottom - page.bounds.height
            page.setContentOffset(CGPoint(x: 0, y: max(-page.adjustedContentInset.top, end)), animated: false)
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(bottomInset, "\(name): no scrolling page"), above, name)
        try keep(image, as: name)
    }

    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        guard !view.isHidden else { return [] }
        let own = (view as? UIScrollView).map { [$0] } ?? []
        return own + view.subviews.flatMap { scrollViews(in: $0) }
    }

    // MARK: Large titles

    /// The large title of a list is really drawn (`ThemeAppearance`).
    func testLargeTitlesAreDrawn() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            func titled(_ title: String) -> UIImage {
                draw(NavigationStack { List { Text("Row").cardRows() }.themedList().navigationTitle(title) }, style: style)
            }
            let with = titled("Your Crews"), without = titled(" ")
            try keep(with, as: "title-\(style == .dark ? "dark" : "light")")
            XCTAssertGreaterThan(Self.differentPixels(with, without, rows: 60..<190), 300, "no title in \(style.rawValue)")
        }
    }

    /// The safe answer in an alert is ink, so that it doesn't look like the red one (`questions`).
    func testTheSafeAnswerInAnAlertIsInk() async throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let window = show(Theme.background.questions {
                $0.alert("Leave Lab Rats?", isPresented: .constant(true)) {
                    Button("Leave", role: .destructive) {}
                    Button("Stay", role: .cancel) {}
                }
            }, style: style)
            var isShown = false
            for _ in 0..<50 where !isShown {
                try await Task.sleep(for: .milliseconds(100))
                isShown = window.rootViewController?.presentedViewController != nil
            }
            try await Task.sleep(for: .seconds(1))   // it springs in
            let name = style == .dark ? "dark" : "light", image = picture(of: window)
            hide(window)
            try keep(image, as: "alert-\(name)")
            XCTAssertTrue(isShown, "no alert in \(name)")
            // What is drawn: whichever view iOS takes the colour from.
            XCTAssertLessThan(Self.pixels(image, like: ThemeToken.accentLine.uiColor, style), 5, "accentLine in the alert, \(name)")
        }
    }

    private static func pixels(_ image: UIImage, like color: UIColor, _ style: UIUserInterfaceStyle) -> Int {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&red, green: &green, blue: &blue, alpha: nil)
        let wanted = [red, green, blue].map { Int($0 * 255) }, all = pixels(image)
        return (0..<width * height).filter { i in (0..<3).allSatisfy { abs(Int(all[4 * i + $0]) - wanted[$0]) < 14 } }.count
    }

    /// Pixels that differ in a band of the screen (points).
    private static func differentPixels(_ a: UIImage, _ b: UIImage, rows: Range<Int>) -> Int {
        let p = pixels(a), q = pixels(b)
        return (rows.lowerBound * width..<rows.upperBound * width).filter { i in
            (0..<3).contains { abs(Int(p[4 * i + $0]) - Int(q[4 * i + $0])) > 60 }
        }.count
    }

    private static let width = Int(size.width), height = Int(size.height)

    /// RGBA, one pixel per point, top row first.
    private static func pixels(_ image: UIImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height * 4)
        out.withUnsafeMutableBytes { buffer in
            guard let cg = image.cgImage,
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return out
    }

    // MARK: Drawing

    private func shoot<Screen: View>(_ name: String, dark: Bool = true, light: Bool = true, @ViewBuilder _ screen: () -> Screen) throws {
        for style in [UIUserInterfaceStyle.dark, .light] where style == .dark ? dark : light {
            let image = draw(screen(), style: style)
            XCTAssertGreaterThan(Self.distinctColors(image), 4, "\(name) is blank")
            try keep(image, as: "\(name)-\(style == .dark ? "dark" : "light")")
        }
    }

    /// The same in an async test, with the pictures loaded: they arrive on the main queue, which `shoot`
    /// holds there.
    private func shootLoaded<Screen: View>(_ name: String, light: Bool = true, @ViewBuilder _ screen: () -> Screen) async throws {
        for style in [UIUserInterfaceStyle.dark, .light] where style == .dark || light {
            let window = show(screen(), style: style)
            try await Task.sleep(for: .seconds(1))
            let image = picture(of: window)
            hide(window)
            XCTAssertGreaterThan(Self.distinctColors(image), 4, "\(name) is blank")
            try keep(image, as: "\(name)-\(style == .dark ? "dark" : "light")")
        }
    }

    private func keep(_ image: UIImage, as name: String) throws {
        guard let folder = Self.shotsFolder else { return }
        try image.jpegData(compressionQuality: 0.6)?.write(to: folder.appendingPathComponent("\(name).jpg"))
    }

    /// `act`: something to do once it's on screen, before the picture.
    private func draw<Screen: View>(_ screen: Screen, style: UIUserInterfaceStyle, wait: TimeInterval = 0.7,
                                    act: ((UIWindow) -> Void)? = nil) -> UIImage {
        let window = show(screen, style: style)
        // Pictures and lists fill in on the main queue.
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        if let act {
            act(window)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        defer { hide(window) }
        return picture(of: window)
    }

    private func show(_ screen: some View, style: UIUserInterfaceStyle) -> UIWindow {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: Self.size)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: screen.tendanceTheme())
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func hide(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private func picture(of window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: Self.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// Colours in a 40 × 40 reduction of the picture.
    private static func distinctColors(_ image: UIImage) -> Int {
        let side = 40
        var pixels = [UInt32](repeating: 0, count: side * side)
        guard let cg = image.cgImage,
              let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return 0 }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        return Set(pixels).count
    }
}
