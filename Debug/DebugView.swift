import SwiftUI

/// Test-build switches and state.
struct DebugView: View {
    @State private var abEnabled = CLMonitorAB.shared.isEnabled
    @State private var regions: [String] = []
    @State private var yearbook: YearbookCenter.Entry?
    @State private var noYearbook = false
    @State private var lastProblem: SyncTrouble.Last?
    @AppStorage(SetupView.doneKey) private var setupDone = true
    @AppStorage(DataFlags.useFakeDataKey) private var useFakeData = true
    @AppStorage(DataFlags.countTestClassesKey) private var countTestClasses = false

    var body: some View {
        Form {
            Section {
                Toggle("Use fake data", isOn: $useFakeData)
                    .onChange(of: useFakeData) { _, _ in AppDataModel.shared.reload() }
                Toggle("Count test classes in stats", isOn: $countTestClasses)
                    .onChange(of: countTestClasses) { _, _ in AppDataModel.shared.reload() }
            } header: {
                Text("Home data")
            } footer: {
                Text("Fake data: Home shows a seeded six-week history (you are Alex), plus a sample season tagged FAKE DATA when you haven't set one. Off: your real tracked classes, with your real Crews if you joined one (Me, the button at the top right, “Join or start a Crew”), otherwise next to fake friends. Count test classes: a home/library test class counts like a real one in your own numbers on this phone. Your Crews never get test classes.")
            }
            .cardRows()

            if useFakeData { FakeDataOptionsSection() }

            Section {
                Toggle("CLMonitor A/B on test place", isOn: $abEnabled)
                    .onChange(of: abEnabled) { _, on in CLMonitorAB.shared.isEnabled = on }
            } footer: {
                Text("Also watches the first test place with CLMonitor and logs clmonitor.event lines next to the classic region.enter/exit lines.")
            }
            .cardRows()

            Section("State") {
                LabeledContent("Firebase", value: FirebaseBootstrap.isConfigured
                               ? "on (\(FirebaseBootstrap.projectID ?? "?"))" : "off (no config in this build)")
                LabeledContent("Firebase user", value: FirebaseBootstrap.isConfigured
                               ? (FirebaseIdentity.currentUID ?? "not signed in") : "–")
                LabeledContent("Last Crew problem", value: lastProblem.map { "\($0.problem.code) (\($0.what))" } ?? "none")
                if let lastProblem {
                    Text("\(lastProblem.date.formatted(date: .abbreviated, time: .shortened)): \(lastProblem.problem.ownerHint)")
                        .font(.caption)
                }
                LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "?")
                LabeledContent("App Group", value: AppGroup.isAvailable ? "available" : "missing (local fallback)")
                LabeledContent("Continuous updates", value: TrackingEngine.shared.isTrackingContinuously ? "on" : "off")
                LabeledContent("Classic regions", value: "\(regions.count)")
                ForEach(regions, id: \.self) { id in
                    Text(id).font(.caption.monospaced())
                }
            }
            .cardRows()

            Section {
                Button("Run health check now") {
                    TrackingEngine.shared.runHealthCheck()
                    reload()
                }
                Button("Re-register regions") {
                    TrackingEngine.shared.refreshRegions()
                    reload()
                }
                Button("Show setup again") { setupDone = false }
                Button("Show a new badge") { BadgeCenter.shared.showNewestAgain() }
                if !useFakeData {
                    Button("Show this semester’s yearbook so far") {
                        yearbook = YearbookCenter.shared.soFar()
                        noYearbook = yearbook == nil
                    }
                }
            } footer: {
                if noYearbook { Text("No yearbook yet: it needs a Crew that has loaded and a class with a result.") }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Debug")
        .fullScreenCover(item: $yearbook) { YearbookScreen(entry: $0) }
        .onAppear { reload() }
    }

    private func reload() {
        regions = TrackingEngine.shared.monitoredRegionIdentifiers
        lastProblem = SyncTrouble.last()
    }
}
