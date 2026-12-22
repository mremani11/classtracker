import XCTest
import SwiftUI
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Every stage 4 screen drawn for real at 402 × 874 pt with fake data, in light and dark: it must show
/// something. (Set `shotsFolder` on a scratch branch to keep the pictures and compare them with
/// `docs/design/screens`.)
@MainActor
final class ScreenRenderTests: XCTestCase {
    private static let shotsFolder: URL? = nil
    private static let size = CGSize(width: 402, height: 874)

    private var router: TabRouter { TabRouter.shared }

    override func setUp() async throws {
        DataFlags.useFakeData = true
        try await load(crews: 2)
    }

    override func tearDown() async throws {
        for key in [DataFlags.useFakeDataKey, DataFlags.fakeCrewCountKey, FakePreview.homeKey, FakePreview.unsureKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        router.select(.home)
        router.pickOnHome(nil)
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

    private func preview(_ home: FakePreview.Home) { UserDefaults.standard.set(home.rawValue, forKey: FakePreview.homeKey) }

    // MARK: Screens

    func testHome() throws {
        preview(.automatic)
        try shoot("home") { MainTabView() }
        router.pickOnHome("circle-2")
        try shoot("home-lab-rats") { MainTabView() }
        router.pickOnHome(nil)
        for state in [FakePreview.Home.caughtUp, .passed, .recap] {
            preview(state)
            try shoot("home-\(state.rawValue)", dark: true, light: false) { MainTabView() }
        }
    }

    func testHomeWithTenCrews() async throws {
        try await load(crews: 10)
        try shoot("home-ten", dark: true, light: false) { MainTabView() }
        let crews = CrewScreens.crews(now: .now)
        try shoot("home-ten-list", dark: true, light: false) {
            CrewListSheet(crews: crews, showsAll: true, selected: nil, pick: { _ in }).background(Theme.bar)
        }
    }

    func testStoriesAndComments() throws {
        try shoot("stories", dark: true, light: false) { StoriesView(request: .init()) }
        let photo = try XCTUnwrap(CrewScreens.photos(CrewScreens.crews(now: .now)).last)
        try shoot("comments") { CommentsScreen(photo: photo) }
        try shoot("stories-done", dark: true, light: false) {
            StoriesDone(crewID: "circle-1", isEmpty: false, close: {}, watch: { _ in }, playRecap: { _ in }).background(Color.black)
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
        for mark in [ClassMark.upcoming, .off, .unsure] {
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

    func testSnapButtonAndLargestText() throws {
        try shoot("snap") {
            SnapButton(className: "BIO 201", action: {}).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background)
        }
        for tab in [TabRouter.Tab.home, .board, .me] {
            router.select(tab)
            try shoot("large-\(tab)", dark: true, light: false) { MainTabView().dynamicTypeSize(.accessibility3) }
        }
    }

    // MARK: Drawing

    private func shoot<Screen: View>(_ name: String, dark: Bool = true, light: Bool = true, @ViewBuilder _ screen: () -> Screen) throws {
        for style in [UIUserInterfaceStyle.dark, .light] where style == .dark ? dark : light {
            let image = draw(screen(), style: style)
            XCTAssertGreaterThan(Self.distinctColors(image), 4, "\(name) is blank")
            guard let folder = Self.shotsFolder else { continue }
            let file = folder.appendingPathComponent("\(name)-\(style == .dark ? "dark" : "light").jpg")
            try image.jpegData(compressionQuality: 0.85)?.write(to: file)
        }
    }

    private func draw<Screen: View>(_ screen: Screen, style: UIUserInterfaceStyle) -> UIImage {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: Self.size)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: screen.tendanceTheme())
        window.isHidden = false
        window.layoutIfNeeded()
        // Pictures and lists fill in on the main queue.
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: Self.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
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
