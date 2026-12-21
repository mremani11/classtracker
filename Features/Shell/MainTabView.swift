import SwiftUI

/// App shell after setup. Each tab's root view lives in its own feature folder.
/// The test/debug screens from Step 1 stay reachable under Settings.
///
/// Last week's recap takes over the screen on the first open after the week closes
/// (`RecapCenter`); "See the board" closes it and shows Home.
struct MainTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0

    private var recaps: RecapCenter { RecapCenter.shared }

    var body: some View {
        TabView(selection: $tab) {
            HomeTab()
                .tabItem { Label("Home", systemImage: "house") }
                .tag(0)
            FeedTab()
                .tabItem { Label("Feed", systemImage: "bubble.left.and.bubble.right.fill") }
                .tag(1)
            TimetableTab()
                .tabItem { Label("Timetable", systemImage: "calendar") }
                .tag(2)
            ArchiveTab()
                .tabItem { Label("Photos", systemImage: "photo.on.rectangle") }
                .tag(3)
            HomeView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(4)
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
        .onAppear { recaps.check() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { recaps.check() }
        }
    }
}
