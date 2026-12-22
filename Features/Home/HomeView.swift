import SwiftUI

/// Settings (test build): the Location line, health banner, then links to the test screens.
struct HomeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var problems: [HealthCheck.Problem] = []
    @State private var locationOn = LocationSetting.isOn

    var body: some View {
        NavigationStack {
            List {
                if !problems.isEmpty {
                    Section {
                        HealthBanner(problems: problems)
                    }
                    .listRowBackground(Theme.accent)
                }

                Section("Classes") {
                    NavigationLink {
                        LocationSettingView()
                    } label: {
                        LabeledContent("Location", value: locationOn ? "On" : "Off")
                    }
                }
                .cardRows()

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
                        LabeledContent("Your Crews", value: SyncProvider.shared.statusText)
                    }
                    .accessibilityIdentifier("settings.crews")
                } header: {
                    Text("Crews")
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
        locationOn = LocationSetting.isOn
    }
}

/// Problems from `HealthCheck`. Location problems only exist while the Location setting is on;
/// with it off, only the signing-expiry warning can show here.
struct HealthBanner: View {
    var problems: [HealthCheck.Problem]

    private var hasLocationProblem: Bool { problems.contains(where: \.isLocation) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(hasLocationProblem ? "Tracking needs a fix" : "Heads up",
                  systemImage: hasLocationProblem ? "exclamationmark.triangle.fill" : "clock.fill")
                .font(.figtree(.headline))
            ForEach(problems, id: \.self) { problem in
                Text("• " + problem.rawValue).font(.figtree(.footnote))
            }
            if hasLocationProblem {
                OpenSettingsButton()
                    .buttonStyle(.bordered)
                    .tint(Theme.onAccent)
            }
        }
        .foregroundStyle(Theme.onAccent)
        .padding(.vertical, 4)
    }
}
