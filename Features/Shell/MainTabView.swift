import SwiftUI

/// App shell after setup: Home, Crew and Me in the floating pill. Each tab's root view lives in its own
/// feature folder; the timetable, Settings and the test screens are under Me.
///
/// The pages are side by side and follow the finger sideways (`Swiping`); each stays as it was left.
/// `FloatingTabBar` sits over them, 24 pt from the bottom. Stories (the photos) are no tab: they come up from
/// below over the page they were opened from, start afresh each time and fill the whole screen. Once they have
/// come to rest the bar slips away, and it's back as soon as a finger moves them.
///
/// While a class is on (camera window open) "Snap <class>" sits just above the bar and opens the
/// camera.
struct MainTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var look
    @Environment(\.dynamicTypeSize) private var textSize
    /// Tabs that were on screen, or soon can be: made once, then kept.
    @State private var made: Set<TabRouter.Tab> = []
    /// The status bar has the camera's cut-out next to it: hiding the clock doesn't move the pages.
    @State private var hasCutOut = false
    @State private var gate: CheckInGate.Result = .refused(.noClassNow)
    @ObservedObject private var camera = PhotoRouter.shared
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    private var router: TabRouter { TabRouter.shared }
    private var swiping: Swiping { Swiping.shared }
    private var recaps: RecapCenter { RecapCenter.shared }

    private static let tabs = [
        TabBarItem(id: TabRouter.Tab.home.rawValue, label: "Home", systemImage: "house", icon: .home),
        TabBarItem(id: TabRouter.Tab.board.rawValue, label: "Crew", systemImage: "chart.bar", icon: .board),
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
                ForEach(TabRouter.Tab.allCases, id: \.self) { tab in
                    if made.contains(tab) || swiping.isInWindow(tab) {
                        KeptPage(isOnScreen: swiping.isInWindow(tab)) { page(tab).environment(\.tabPage, tab) }
                            .ignoresSafeArea()
                            .modifier(SideBySide(tab: tab))
                    }
                }
                if let request = router.stories {
                    StoriesPage(request: request)
                        .modifier(HangsOverItsTab())
                        .id(request.id)
                        .transition(.identity)
                        .zIndex(1)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .onChange(of: geo.safeAreaInsets.top, initial: true) { _, top in if top > 24 { hasCutOut = true } }
            .onChange(of: geo.size.width, initial: true) { _, width in swiping.width = width }
            .onChange(of: geo.size.height + geo.safeAreaInsets.top + inset, initial: true) { _, height in swiping.height = height }
            .environment(\.tabBarClearance, Self.clearance(inset: inset, snapShown: snapShown, textSize: textSize))
            .environment(\.classOn, gate.occurrence)
            .overlay(alignment: .bottom) {
                if !swiping.isBarAway {   // hiding it would leave it there for VoiceOver
                    VStack(spacing: SnapButton.gap) {
                        if snapShown, let occurrence = gate.occurrence {
                            SnapButton(className: occurrence.meeting.className) { camera.show(occurrenceID: occurrence.id) }
                                .transition(.opacity)
                        }
                        SwipingTabBar(items: Self.tabs, selection: selection)
                    }
                    .background { SwipeZone() }   // no swipe starts on the bar
                    .padding(.bottom, FloatingTabBar.bottomGap - inset)
                    .calmAnimation(snapShown, reduceMotion: reduceMotion)
                    .transition(barLeaves)
                }
            }
        }
        .background {
            PanWatcher(begins: { swiping.begin($0) }, moves: { swiping.move($0) }, ends: { swiping.end($0, speed: $1) })
        }
        // The clock is black in the light look, and Stories are dark. On an iPhone SE its room would go with it.
        .statusBarHidden(look == .light && swiping.isBarAway && hasCutOut)
        .onChange(of: reduceMotion, initial: true) { _, calm in swiping.reduceMotion = calm }
        .onChange(of: router.tab, initial: true) { _, tab in made.insert(tab) }
        .onChange(of: router.tab) { _, _ in swiping.screenChanged() }
        // The first time only when Stories are open already: nothing has changed then, and it would end a drag.
        .onChange(of: router.stories?.id, initial: true) { old, new in if old != new || new != nil { swiping.screenChanged() } }
        // The card of a badge leaves when they come, also when they're open before the first drawing; one I haven't
        // seen comes after.
        .onChange(of: router.stories?.id, initial: true) { _, id in if id != nil { BadgeCenter.shared.standAside() } }
        .onChange(of: swiping.isBarAway) { _, _ in AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: swiping.isMovingTabs) { _, moving in
            if moving { made.formUnion(TabRouter.Tab.allCases) }
        }
        .task {
            // Not while the app opens: a moment later, so that the first swipe has them ready.
            try? await Task.sleep(for: .seconds(1.5))
            made.formUnion(TabRouter.Tab.allCases)
        }
        // From here and not from Home: "See the Crew" closes it and leaves Home in one step, and what a page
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
        .asksAboutAlerts()
        .newBadgeMoments()
        .saysSongNotices()
        .saysRemovals()
        .showsFeedback(.above(FloatingTabBar.contentClearance(textSize) + snapRoom))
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

    private var barLeaves: AnyTransition {
        reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity)
    }

    @ViewBuilder
    private func page(_ tab: TabRouter.Tab) -> some View {
        switch tab {
        case .board: BoardTab()
        case .me: MeTab()
        case .home: HomeTab()
        }
    }

    /// Room for the pill and the Snap button above the safe area, plus a little air (`clearsTabBar`).
    static func clearance(inset: CGFloat, snapShown: Bool, textSize: DynamicTypeSize = .large) -> CGFloat {
        max(0, FloatingTabBar.contentClearance(textSize) - inset) + 12 + (snapShown ? SnapButton.height(textSize) + SnapButton.gap : 0)
    }

    private var snapRoom: CGFloat { snapShown ? SnapButton.height(textSize) + SnapButton.gap : 0 }

    /// Not on Home, whose own round button does the same (decision D60).
    private var snapShown: Bool { gate.occurrence != nil && router.tab != .home }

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

/// On its own, so that what its photos are made from redraws only this.
private struct StoriesPage: View {
    var request: TabRouter.StoriesRequest

    var body: some View { StoriesView(request: request, isUp: Swiping.shared.landed == request.id) }
}

/// The bar on its own, so that a moving finger redraws only this. Its highlight goes with the pages.
private struct SwipingTabBar: View {
    var items: [TabBarItem]
    @Binding var selection: Int

    var body: some View {
        FloatingTabBar(items: items, selection: $selection, position: Swiping.shared.barPosition)
    }
}

/// "Snap BIO 201": the one apricot button, only while a class is on.
struct SnapButton: View {
    var className: String
    var action: () -> Void

    /// 14 pt between the button and the tab bar.
    static let gap: CGFloat = 14
    /// 52 pt, and more with large text, up to the size where the words of the bar stop growing too.
    static func height(_ textSize: DynamicTypeSize = .large) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(textSize, FloatingTabBar.largestText)))
        return max(52, (UIFontMetrics(forTextStyle: .body).scaledValue(for: 16, compatibleWith: traits) * 1.2 + 16).rounded(.up))
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                SVGIcon.camera.stroked(size: 18, lineWidth: 2.2, round: false)
                Text("Snap \(className)").lineLimit(1)
            }
        }
        .buttonStyle(PrimaryButtonStyle(fullWidth: false))
        .dynamicTypeSize(...FloatingTabBar.largestText)
        .padding(.horizontal, 20)
        .accessibilityHint("Opens the camera")
        .accessibilityIdentifier("home.snap")
    }
}
