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
        preview(.newPhoto)
        router.pickOnHome("circle-2")
        try shoot("home-lab-rats") { MainTabView() }
        router.pickOnHome(nil)
        for state in [FakePreview.Home.newPhoto, .caughtUp, .passed, .recap] {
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

    // MARK: The floating tab bar

    /// The last row of every tab scrolls clear of the bar.
    func testEveryTabScrollsClearOfTheTabBar() throws {
        for tab in [TabRouter.Tab.home, .board, .me] {
            router.select(tab)
            try assertClearsTheBar("bottom-\(tab)") { MainTabView() }
        }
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
        try assertClearsTheBar("bottom-pushed-snap", above: FloatingTabBar.contentClearance + SnapButton.height + SnapButton.gap,
                               wait: 1.6) { PushingTab(snapStarts: true) }
    }

    private func assertClearsTheBar<Screen: View>(_ name: String, above: CGFloat = FloatingTabBar.contentClearance,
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

    private func keep(_ image: UIImage, as name: String) throws {
        guard let folder = Self.shotsFolder else { return }
        try image.jpegData(compressionQuality: 0.85)?.write(to: folder.appendingPathComponent("\(name).jpg"))
    }

    /// `act`: something to do once it's on screen, before the picture.
    private func draw<Screen: View>(_ screen: Screen, style: UIUserInterfaceStyle, wait: TimeInterval = 0.7,
                                    act: ((UIWindow) -> Void)? = nil) -> UIImage {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: Self.size)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: screen.tendanceTheme())
        window.isHidden = false
        window.layoutIfNeeded()
        // Pictures and lists fill in on the main queue.
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        if let act {
            act(window)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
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
