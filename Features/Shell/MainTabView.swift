import SwiftUI

/// App shell after setup: Home, Stories, Board and Me in the floating pill. Each tab's root view lives
/// in its own feature folder; the timetable, Settings and the test screens are under Me.
///
/// The system tab bar is hidden and `FloatingTabBar` sits over the tabs, 24 pt from the bottom.
/// Stories isn't a page under the bar: it opens over the whole screen (`TabRouter.stories`).
///
/// While a class is on (camera window open) "Snap <class>" sits just above the bar and opens the
/// camera.
struct MainTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var gate: CheckInGate.Result = .refused(.noClassNow)
    @State private var showCamera = false
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    private var router: TabRouter { TabRouter.shared }

    private static let tabs = [
        TabBarItem(id: TabRouter.Tab.home.rawValue, label: "Home", systemImage: "house", icon: .home),
        TabBarItem(id: TabRouter.Tab.stories.rawValue, label: "Stories", systemImage: "person.2", icon: .stories),
        TabBarItem(id: TabRouter.Tab.board.rawValue, label: "Board", systemImage: "chart.bar", icon: .board),
        TabBarItem(id: TabRouter.Tab.me.rawValue, label: "Me", systemImage: "person", icon: .me),
    ]

    private var selection: Binding<Int> {
        Binding(get: { router.tab.rawValue },
                set: { raw in
                    if let tab = TabRouter.Tab(rawValue: raw) { router.select(tab) }
                })
    }

    var body: some View {
        GeometryReader { geo in
            // The pill sits 24 pt from the bottom edge of the screen, over the home indicator's area.
            let inset = geo.safeAreaInsets.bottom
            TabView(selection: selection) {
                HomeTab()
                    .floatingTabBarContent(inset: inset, snapShown: snapShown)
                    .tag(TabRouter.Tab.home.rawValue)
                BoardTab()
                    .floatingTabBarContent(inset: inset, snapShown: snapShown)
                    .tag(TabRouter.Tab.board.rawValue)
                MeTab()
                    .floatingTabBarContent(inset: inset, snapShown: snapShown)
                    .tag(TabRouter.Tab.me.rawValue)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: SnapButton.gap) {
                    if let occurrence = gate.occurrence {
                        SnapButton(className: occurrence.meeting.className) { showCamera = true }
                            .transition(.opacity)
                    }
                    FloatingTabBar(items: Self.tabs, selection: selection)
                }
                .padding(.bottom, FloatingTabBar.bottomGap - inset)
                .calmAnimation(snapShown, reduceMotion: reduceMotion)
            }
        }
        .background {
            // On its own view: one view presents one full-screen cover.
            Color.clear.fullScreenCover(isPresented: $showCamera, onDismiss: refresh) {
                CameraCheckInView(occurrenceID: gate.occurrence?.id)
            }
        }
        .fullScreenCover(item: Binding(get: { router.stories }, set: { router.stories = $0 })) { request in
            StoriesView(request: request)
        }
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refreshGate() }
        .onChange(of: router.tab) { _, _ in refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
    }

    private var snapShown: Bool { gate.occurrence != nil }

    private func refreshGate() {
        let now = CheckInStatus.current()
        if now != gate { gate = now }
    }

    /// Everything the tabs show, recomputed; cheap (see `AppDataModel.reload`).
    private func refresh() {
        refreshGate()
        TrackingEngine.shared.runHealthCheck()
        AppDataModel.shared.reload()
        RecapCenter.shared.check()
    }
}

/// "Snap BIO 201": the one apricot button, only while a class is on.
struct SnapButton: View {
    var className: String
    var action: () -> Void

    /// 14 pt between the button and the tab bar.
    static let gap: CGFloat = 14
    static let height: CGFloat = 52

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                SVGIcon.camera.stroked(size: 18, lineWidth: 2.2, round: false)
                Text("Snap \(className)").lineLimit(1)
            }
        }
        .buttonStyle(PrimaryButtonStyle(fullWidth: false))
        .padding(.horizontal, 20)
        .accessibilityHint("Opens the camera")
    }
}

private extension View {
    /// A tab's content under the floating bar: the system tab bar hidden, and room kept at the
    /// bottom so the last row can scroll clear of the pill (and of the Snap button).
    func floatingTabBarContent(inset: CGFloat, snapShown: Bool) -> some View {
        let bar = max(0, FloatingTabBar.contentClearance - inset) + 12
        return toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: bar + (snapShown ? SnapButton.height + SnapButton.gap : 0))
            }
    }
}
