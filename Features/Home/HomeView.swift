import SwiftUI

/// Test build home: red health banner, then links to the test screens.
struct HomeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var problems: [HealthCheck.Problem] = []

    var body: some View {
        NavigationStack {
            List {
                if !problems.isEmpty {
                    Section {
                        HealthBanner(problems: problems)
                    }
                    .listRowBackground(Color.red)
                }

                MissedPostsSection()

                Section {
                    NavigationLink {
                        SeasonEditorView()
                    } label: {
                        LabeledContent("Season", value: seasonLabel)
                    }
                } header: {
                    Text("Scoring")
                } footer: {
                    Text("Weekly (Mon–Sun) and monthly winners are automatic. The season is a date range you choose, with its own leaderboard and title.")
                }

                Section {
                    NavigationLink {
                        CircleView()
                    } label: {
                        LabeledContent("Your circle", value: SyncProvider.shared.statusText)
                    }
                } header: {
                    Text("Circle")
                }

                Section("Test") {
                    NavigationLink("Test classes and today's records") { TestClassView() }
                    NavigationLink("Tracking log") { LogView() }
                }

                Section("Debug") {
                    NavigationLink("Debug settings") { DebugView() }
                }
            }
            .navigationTitle("Class Tracker")
            .refreshable { refreshHealth() }
        }
        .onAppear { refreshHealth() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshHealth() }
        }
        .onReceive(NotificationCenter.default.publisher(for: TrackingEngine.authorizationChanged)) { _ in
            refreshHealth()
        }
    }

    /// The circle's season when in a circle (a circle setting), else the one saved on this phone.
    private var seasonLabel: String {
        let model = AppDataModel.shared
        if model.seasonIsGroupSetting {
            return SocialModel.shared.settings(at: .now)?.season?.name ?? "Not set"
        }
        return model.savedSeason?.name ?? "Not set"
    }

    private func refreshHealth() {
        TrackingEngine.shared.runHealthCheck()
        problems = HealthCheck.current
    }
}

struct HealthBanner: View {
    var problems: [HealthCheck.Problem]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Tracking needs a fix", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            ForEach(problems, id: \.self) { problem in
                Text("• " + problem.rawValue).font(.footnote)
            }
            OpenSettingsButton()
                .buttonStyle(.bordered)
                .tint(.white)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 4)
    }
}

/// My own opt-out of missed-class auto-posts, with an honest note about what friends see.
private struct MissedPostsSection: View {
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        let social = SocialModel.shared
        Section {
            Toggle("Post my missed classes", isOn: Binding(
                get: { !(social.me?.optedOutOfMissedPosts ?? false) },
                set: { post in update(optedOut: !post) }))
                .disabled(!social.inGroup || busy)
            if social.me?.optedOutOfMissedPosts == true {
                HStack(spacing: 6) {
                    Text("Friends see this next to your name:").font(.footnote).foregroundStyle(.secondary)
                    OptedOutBadge(compact: true)
                }
            }
            InlineError(message: error)
        } header: {
            Text("Social")
        } footer: {
            Text(social.inGroup
                 ? "On by default: when you miss a class, your circle's feed says so (and when a streak ends). Turning it off hides those posts, but it isn't secret: everyone sees a badge next to your name on the leaderboard, and your scores still count every class."
                 : "Missed-class posts belong to your circle. Join one first.")
        }
    }

    private func update(optedOut: Bool) {
        busy = true
        Task {
            let message = await SocialModel.shared.setMissedPostsOptOut(optedOut)
            busy = false
            error = message
            if message == nil { Haptics.success() } else { Haptics.warning() }
        }
    }
}
