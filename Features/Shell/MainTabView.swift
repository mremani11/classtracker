import SwiftUI

/// App shell after setup. Each tab's root view lives in its own feature folder.
/// The test/debug screens from Step 1 stay reachable under Settings.
struct MainTabView: View {
    var body: some View {
        TabView {
            HomeTab()
                .tabItem { Label("Home", systemImage: "house") }
            FeedTab()
                .tabItem { Label("Feed", systemImage: "bubble.left.and.bubble.right.fill") }
            TimetableTab()
                .tabItem { Label("Timetable", systemImage: "calendar") }
            ArchiveTab()
                .tabItem { Label("Photos", systemImage: "photo.on.rectangle") }
            HomeView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}
