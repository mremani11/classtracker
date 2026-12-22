import SwiftUI

/// Test build home: health banner, then links to the test screens.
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
                    .listRowBackground(Theme.accent)
                }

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
                .cardRows()

                Section {
                    NavigationLink {
                        CircleView()
                    } label: {
                        LabeledContent("Your circle", value: SyncProvider.shared.statusText)
                    }
                } header: {
                    Text("Circle")
                }
                .cardRows()

                Section("Test") {
                    NavigationLink("Test classes and today's records") { TestClassView() }
                    NavigationLink("Tracking log") { LogView() }
                }
                .cardRows()

                Section("Debug") {
                    NavigationLink("Debug settings") { DebugView() }
                }
                .cardRows()
            }
            .themedList()
            .navigationTitle("Tendance")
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
                .font(.figtree(.headline))
            ForEach(problems, id: \.self) { problem in
                Text("• " + problem.rawValue).font(.figtree(.footnote))
            }
            OpenSettingsButton()
                .buttonStyle(.bordered)
                .tint(Theme.onAccent)
        }
        .foregroundStyle(Theme.onAccent)
        .padding(.vertical, 4)
    }
}
