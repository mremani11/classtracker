import SwiftUI

/// Test-build switches and state.
struct DebugView: View {
    @State private var abEnabled = CLMonitorAB.shared.isEnabled
    @State private var regions: [String] = []
    @AppStorage(SetupView.doneKey) private var setupDone = true

    var body: some View {
        Form {
            Section {
                Toggle("CLMonitor A/B on test place", isOn: $abEnabled)
                    .onChange(of: abEnabled) { _, on in CLMonitorAB.shared.isEnabled = on }
            } footer: {
                Text("Also watches the first test place with CLMonitor and logs clmonitor.event lines next to the classic region.enter/exit lines.")
            }

            Section("State") {
                LabeledContent("App Group", value: AppGroup.isAvailable ? "available" : "missing (local fallback)")
                LabeledContent("Continuous updates", value: TrackingEngine.shared.isTrackingContinuously ? "on" : "off")
                LabeledContent("Classic regions", value: "\(regions.count)")
                ForEach(regions, id: \.self) { id in
                    Text(id).font(.caption.monospaced())
                }
            }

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
            }
        }
        .navigationTitle("Debug")
        .onAppear { reload() }
    }

    private func reload() {
        regions = TrackingEngine.shared.monitoredRegionIdentifiers
    }
}
