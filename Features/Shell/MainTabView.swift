import SwiftUI

/// App shell after setup. Each tab's root view lives in its own feature folder.
/// The test/debug screens from Step 1 stay reachable under Settings.
///
/// The system tab bar is hidden and the floating Tendance pill (`FloatingTabBar`) sits over the
/// tabs, 24 pt from the bottom. Stage 4 changes the tab set; today's five stay for now.
///
/// Last week's recap takes over the screen on the first open after the week closes
/// (`RecapCenter`); "See the board" closes it and shows Home.
struct MainTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0

    private var recaps: RecapCenter { RecapCenter.shared }

    private static let tabs = [
        TabBarItem(id: 0, label: "Home", systemImage: "house"),
        TabBarItem(id: 1, label: "Feed", systemImage: "bubble.left.and.bubble.right"),
        TabBarItem(id: 2, label: "Timetable", systemImage: "calendar"),
        TabBarItem(id: 3, label: "Photos", systemImage: "photo.on.rectangle"),
        TabBarItem(id: 4, label: "Settings", systemImage: "gearshape"),
    ]

    var body: some View {
        TabView(selection: $tab) {
            HomeTab()
                .floatingTabBarContent()
                .tag(0)
            FeedTab()
                .floatingTabBarContent()
                .tag(1)
            TimetableTab()
                .floatingTabBarContent()
                .tag(2)
            ArchiveTab()
                .floatingTabBarContent()
                .tag(3)
            HomeView()
                .floatingTabBarContent()
                .tag(4)
        }
        .overlay(alignment: .bottom) {
            FloatingTabBar(items: Self.tabs, selection: $tab)
                .padding(.bottom, FloatingTabBar.bottomGap)
                .ignoresSafeArea(edges: .bottom)
        }
        .fullScreenCover(isPresented: Binding(
            get: { recaps.takeover != nil },
            set: { shown in if !shown { recaps.dismissTakeover() } }
        )) {
            if let recap = recaps.takeover {
                RecapScreen(recap: recap,
                            onClose: { recaps.dismissTakeover() },
                            onSeeBoard: {
                                recaps.dismissTakeover()
                                tab = 0
                            })
            }
        }
        .newBadgeMoments()
        .onAppear { recaps.check() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { recaps.check() }
        }
    }
}

private extension View {
    /// A tab's content under the floating bar: the system tab bar hidden, and room kept at the
    /// bottom so the last row can scroll clear of the pill.
    func floatingTabBarContent() -> some View {
        toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: FloatingTabBar.contentClearance)
            }
    }
}
