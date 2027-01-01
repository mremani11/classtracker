import SwiftUI
import ClassDomain

/// Settings → More: what you rarely need. The test and debug screens are out of the way: press the version at the
/// bottom for two seconds (`TestScreens`). They are there by themselves while something in them is on.
struct MoreSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var signingExpires = false
    @AppStorage(TestScreens.key) private var askedForTestScreens = false
    @State private var showsTestScreens = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsTitle(title: "More") { dismiss() }
                if signingExpires {
                    Text(HealthCheck.Problem.signingExpiresSoon.rawValue)
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.inkSoft)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("settings.signing")
                }
                SettingsCard {
                    NavigationLink { BadgeShelfView() } label: { SettingsRow(title: "Badges", value: badgeCount) }
                        .accessibilityIdentifier("settings.badges")
                    NavigationLink { CircleView().plainBack() } label: { SettingsRow(title: CrewInvite.settingsRow, showsLine: false) }
                        .accessibilityIdentifier("settings.crews")
                }
                if showsTestScreens { testScreens }
                VersionLine {
                    askedForTestScreens.toggle()
                    showsTestScreens = TestScreens.areShown()
                }
            }
            .buttonStyle(.pressable)
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .coveredStatusBar()
        .toolbar(.hidden, for: .navigationBar)
        .background(SwipeBack())
        .onAppear(perform: refresh)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
    }

    private var testScreens: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Test screens")
                .font(.figtree(.subheadline, .semibold))
                .foregroundStyle(Theme.accentLine)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            SettingsCard {
                NavigationLink { TestClassView().plainBack() } label: { SettingsRow(title: "Test classes and today’s records") }
                NavigationLink { LogView().plainBack() } label: { SettingsRow(title: "Tracking log") }
                NavigationLink { DebugView().plainBack() } label: {
                    SettingsRow(title: "Debug settings", value: DataFlags.useFakeData ? "Fake data" : "", showsLine: false)
                }
            }
            if !askedForTestScreens {
                Text("Here because fake data or a test class is on.")
                    .font(.figtree(.footnote))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// How many kinds I have; nothing while that's still being worked out.
    private var badgeCount: String {
        guard let badges = AppDataModel.shared.stats?.badges else { return "" }
        return badges.isEmpty ? "None yet" : "\(Badges.tallies(badges).count)"
    }

    private func refresh() {
        TrackingEngine.shared.runHealthCheck()
        signingExpires = HealthCheck.current.contains(.signingExpiresSoon)
        showsTestScreens = TestScreens.areShown()
    }
}

/// Whether "More" shows the test and debug screens.
enum TestScreens {
    /// Asked for by holding the version. Kept, so the owner presses once.
    static let key = "settings.showsTestScreens"

    @MainActor
    static func areShown() -> Bool {
        Unlocks.testScreens(isAskedFor: UserDefaults.standard.bool(forKey: key),
                            isFakeByHand: DataFlags.useFakeData && !DataFlags.showsExamples,
                            countsTestClasses: DataFlags.countTestClasses,
                            hasTestClass: TrackingEngine.shared.schedule.meetings.contains(where: \.isTest))
    }
}

/// "Tendance 0.1.0 (1)" at the end of "More". Held for two seconds it shows the test screens, or hides them again.
private struct VersionLine: View {
    var onHold: () -> Void

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let number = info?["CFBundleShortVersionString"] as? String ?? "", build = info?["CFBundleVersion"] as? String ?? ""
        return "Tendance \(number) (\(build))"
    }()

    var body: some View {
        Text(Self.version)
            .font(.figtree(.footnote))
            .foregroundStyle(Theme.inkMute)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 2) {
                Haptics.success()
                onHold()
            }
            .accessibilityIdentifier("settings.version")
    }
}
