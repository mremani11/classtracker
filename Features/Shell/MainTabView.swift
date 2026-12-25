import SwiftUI

/// App shell after setup: Home, Stories, Board and Me in the floating pill. Each tab's root view lives
/// in its own feature folder; the timetable, Settings and the test screens are under Me.
///
/// The tabs are side by side and follow the finger sideways (`Swiping`); each stays as it was left.
/// `FloatingTabBar` sits over them, 24 pt from the bottom. Stories isn't a page under the bar: it opens over
/// the whole screen (`TabRouter.stories`).
///
/// While a class is on (camera window open) "Snap <class>" sits just above the bar and opens the
/// camera.
struct MainTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Tabs that were on screen, or soon can be: made once, then kept.
    @State private var made: Set<TabRouter.Tab> = []
    @State private var gate: CheckInGate.Result = .refused(.noClassNow)
    @ObservedObject private var camera = PhotoRouter.shared
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    private var router: TabRouter { TabRouter.shared }
    private var swiping: Swiping { Swiping.shared }
    private var recaps: RecapCenter { RecapCenter.shared }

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
            ZStack {
                ForEach(TabRouter.Tab.pages, id: \.self) { tab in
                    if made.contains(tab) || tab == router.tab || swiping.isMovingTabs {
                        KeptPage(isOnScreen: swiping.isInWindow(tab)) { page(tab).environment(\.tabPage, tab) }
                            .ignoresSafeArea()
                            .modifier(SideBySide(row: .tabs, place: tab.page - router.tab.page))
                    }
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .onChange(of: geo.size.width, initial: true) { _, width in swiping.width = width }
            .environment(\.tabBarClearance, Self.clearance(inset: inset, snapShown: snapShown))
            .overlay(alignment: .bottom) {
                if !swiping.isCovered {   // hiding it would leave it there for VoiceOver
                    VStack(spacing: SnapButton.gap) {
                        if let occurrence = gate.occurrence {
                            SnapButton(className: occurrence.meeting.className) { camera.show(occurrenceID: occurrence.id) }
                                .transition(.opacity)
                        }
                        SwipingTabBar(items: Self.tabs, selection: selection)
                    }
                    .background { SwipeZone() }   // no swipe starts on the bar
                    .padding(.bottom, FloatingTabBar.bottomGap - inset)
                    .calmAnimation(snapShown, reduceMotion: reduceMotion)
                    .transition(.identity)
                }
            }
        }
        .background {
            PanWatcher(begins: { swiping.begin($0) }, moves: { swiping.move($0.x) },
                       ends: { moved, speed in swiping.end(moved.x, speed: speed?.x, reduceMotion: reduceMotion) })
        }
        .onChange(of: router.tab, initial: true) { _, tab in made.insert(tab) }
        .onChange(of: router.tab) { _, _ in swiping.screenChanged() }
        .onChange(of: router.stories?.id) { _, _ in swiping.screenChanged() }
        .onChange(of: swiping.isMovingTabs) { _, moving in
            if moving { made.formUnion(TabRouter.Tab.pages) }
        }
        .task {
            // Not while the app opens: a moment later and one at a time, so that the first swipe has them ready.
            try? await Task.sleep(for: .seconds(1.5))
            for tab in TabRouter.Tab.pages where !made.contains(tab) {
                made.insert(tab)
                try? await Task.sleep(for: .seconds(0.3))
            }
        }
        .fullScreenCover(item: Binding(get: { router.stories }, set: { router.stories = $0 })) { request in
            StoriesView(request: request)
        }
        // From here and not from Home: "See the board" closes it and leaves Home in one step, and what a page
        // presents is stuck once the page is out of the window.
        .background {
            Color.clear.fullScreenCover(item: Binding(get: { recaps.turn.open.map { ShownRecap(recap: $0.card.recap) } },
                                                      set: { if $0 == nil { recaps.interrupted() } })) { shown in
                RecapScreen(recap: shown.recap, onClose: { recaps.close() }, onSeeBoard: {
                    recaps.close()
                    router.openBoard()
                })
                .onAppear { recaps.cameUp() }
            }
        }
        .newBadgeMoments()
        .showsFeedback(.above(FloatingTabBar.contentClearance + snapRoom))
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refreshGate() }
        .onChange(of: router.tab) { _, _ in refresh() }
        .onChange(of: camera.cameraRequest) { _, open in
            if open == nil { refresh() }   // a photo may have been taken
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() } else { swiping.reset() }
        }
    }

    @ViewBuilder
    private func page(_ tab: TabRouter.Tab) -> some View {
        switch tab {
        case .board: BoardTab()
        case .me: MeTab()
        case .home, .stories: HomeTab()
        }
    }

    /// Room for the pill and the Snap button above the safe area, plus a little air (`clearsTabBar`).
    static func clearance(inset: CGFloat, snapShown: Bool) -> CGFloat {
        max(0, FloatingTabBar.contentClearance - inset) + 12 + (snapShown ? SnapButton.height + SnapButton.gap : 0)
    }

    private var snapRoom: CGFloat { snapShown ? SnapButton.height + SnapButton.gap : 0 }

    private var snapShown: Bool { gate.occurrence != nil }

    private func refreshGate() {
        let now = CheckInStatus.current()
        guard now != gate else { return }
        let ended = gate.occurrence.map { $0.id != now.occurrence?.id } ?? false
        gate = now
        // A class is just over with the app open: it gets its result now (a photo, or "Were you there?"),
        // not the next time the app comes to the front.
        if ended, ResultBackfill.run() > 0 { AppDataModel.shared.reload() }
    }

    /// Everything the tabs show, recomputed; cheap (see `AppDataModel.reload`).
    private func refresh() {
        refreshGate()
        TrackingEngine.shared.runHealthCheck()
        AppDataModel.shared.reload()
        RecapCenter.shared.check()
    }
}

/// The bar on its own, so that a moving finger redraws only this.
private struct SwipingTabBar: View {
    var items: [TabBarItem]
    @Binding var selection: Int

    var body: some View {
        FloatingTabBar(items: items, selection: $selection, shown: Swiping.shared.tabShown.rawValue)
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
        .accessibilityIdentifier("home.snap")
    }
}
