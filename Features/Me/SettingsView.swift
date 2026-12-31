import SwiftUI
import SwiftData
import UIKit
import UserNotifications
import ClassDomain

/// Settings (`docs/design/screens/11-settings.jpg`): a plain list. Location is one line, off by default. The
/// test and debug screens are out of the way: press the version at the bottom for two seconds (`TestScreens`).
/// They are there by themselves while something in them is on.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var locationOn = LocationSetting.isOn
    @State private var problems: [HealthCheck.Problem] = []
    /// Nil: the timetable can't be opened.
    @State private var classCount: Int? = 0
    @State private var remindersOn: Bool?
    @State private var showTimetable = false
    @AppStorage(TestScreens.key) private var askedForTestScreens = false
    @State private var showsTestScreens = false

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PlainIconButton(icon: .back, label: "Back", color: Theme.ink) { dismiss() }
                .padding(.leading, -10)
                Text("Settings")
                    .titleFont(.largeTitle)
                    .foregroundStyle(Theme.ink)
                    .padding(.top, 8)
                    .accessibilityAddTraits(.isHeader)
                if problems.contains(where: \.isLocation) {
                    HealthBanner(problems: problems.filter(\.isLocation))
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .padding(.top, 22)
                }
                if problems.contains(.signingExpiresSoon) {
                    Text(HealthCheck.Problem.signingExpiresSoon.rawValue)
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.inkSoft)
                        .padding(.top, 14)
                        .accessibilityIdentifier("settings.signing")
                }
                section("Classes") {
                    Button { showTimetable = true } label: {
                        SettingsRow(title: "Timetable", value: timetableValue)
                    }
                    NavigationLink { LocationSettingView().plainBack() } label: {
                        SettingsRow(title: "Location", value: locationOn ? "On" : "Off")
                    }
                }
                section("Notifications") {
                    Button(action: openNotificationSettings) {
                        SettingsRow(title: "Class reminders", value: remindersOn.map { $0 ? "On" : "Off" } ?? "")
                    }
                    .accessibilityHint("Opens the iPhone’s Settings")
                }
                section("Crews") {
                    ForEach(social.crewChoices) { crew in
                        crewRow(id: crew.groupID, name: crew.groupName)
                    }
                    NavigationLink { CircleView().plainBack() } label: { SettingsRow(title: CrewInvite.settingsRow) }
                        .accessibilityIdentifier("settings.crews")
                    if showsSeason {
                        NavigationLink { SeasonEditorView().plainBack() } label: { SettingsRow(title: "Season", value: seasonValue) }
                            .accessibilityIdentifier("settings.season")
                    }
                }
                section("You") {
                    NavigationLink { NameAndPhotoView().plainBack() } label: {
                        SettingsRow(title: "Name and photo", value: NameAndPhotoView.shownName)
                    }
                    NavigationLink { BadgeShelfView() } label: { SettingsRow(title: "Badges", value: badgeCount) }
                        .accessibilityIdentifier("settings.badges")
                }
                if showsTestScreens {
                    section("Test screens") {
                        NavigationLink { TestClassView().plainBack() } label: { SettingsRow(title: "Test classes and today’s records") }
                        NavigationLink { LogView().plainBack() } label: { SettingsRow(title: "Tracking log") }
                        NavigationLink { DebugView().plainBack() } label: {
                            SettingsRow(title: "Debug settings", value: DataFlags.useFakeData ? "Fake data" : "")
                        }
                        if !askedForTestScreens {
                            Text("Here because fake data or a test class is on.")
                                .font(.figtree(.footnote))
                                .foregroundStyle(Theme.inkMute)
                        }
                    }
                }
                VersionLine {
                    askedForTestScreens.toggle()
                    showsTestScreens = TestScreens.areShown()
                }
                    .padding(.top, 22)
            }
            .buttonStyle(.pressable)
            .padding(.horizontal, 20)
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
        .sheet(isPresented: $showTimetable, onDismiss: refresh) {
            // Swipe down to close: a button here would also sit on the class editor and drop its changes.
            TimetableTab().presentationDragIndicator(.visible)
        }
    }

    private func section<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.figtree(.subheadline, .semibold))
                .foregroundStyle(Theme.accentLine)
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
            rows()
        }
        .padding(.top, 22)
    }

    /// A real Crew opens its page (code, members, leaving); a made-up one has nothing behind it.
    @ViewBuilder
    private func crewRow(id: String, name: String) -> some View {
        let people = social.crewSnapshots[id]?.group.memberIDs.count
        let value = people.map { $0 == 1 ? "1 person" : "\($0) people" } ?? ""
        if social.isFake {
            SettingsRow(title: name, value: value, opens: false)
        } else {
            NavigationLink { CircleView().plainBack().onOpening { social.selectCrew(id) } } label: { SettingsRow(title: name, value: value) }
        }
    }

    /// The Crew's season, else the one saved on this phone.
    private var seasonName: String? {
        let model = AppDataModel.shared
        return model.seasonIsGroupSetting ? social.settings(at: .now)?.season?.name : model.savedSeason?.name
    }

    private var seasonValue: String {
        if SeasonChange.waitsForMe(social.snapshot, now: .now) { return "Waiting for your OK" }
        // Still loading: "Not set" could be a lie.
        guard social.hasNoCrew || social.snapshot?.loaded.contains(.bet) == true else { return "" }
        return seasonName ?? "Not set"
    }

    /// A season is a stretch of classes: nothing to set before there are any. This is its only place.
    private var showsSeason: Bool {
        Unlocks.season(classCount: classCount, hasSeason: seasonName != nil, hasResults: !AppDataModel.shared.mySessions.isEmpty,
                       hasChange: SeasonChange.isOpenOrComing(social.snapshot, now: .now))
    }

    /// How many kinds I have; nothing while that's still being worked out.
    private var badgeCount: String {
        guard let badges = AppDataModel.shared.stats?.badges else { return "" }
        return badges.isEmpty ? "None yet" : "\(Badges.tallies(badges).count)"
    }

    private var timetableValue: String {
        guard let classCount else { return "Can’t be opened" }
        return classCount == 0 ? "None yet" : (classCount == 1 ? "1 class" : "\(classCount) classes")
    }

    private func openNotificationSettings() {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func refresh() {
        TrackingEngine.shared.runHealthCheck()
        problems = HealthCheck.current
        locationOn = LocationSetting.isOn
        showsTestScreens = TestScreens.areShown()
        TimetableStore.shared.retry()
        let classes = try? TimetableStore.container?.mainContext.fetch(FetchDescriptor<TimetableClass>())
        classCount = classes?.filter { $0.archivedAt == nil }.count
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            remindersOn = settings.authorizationStatus == .authorized
        }
    }
}

/// Whether Settings shows the test and debug screens.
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

/// "Tendance 0.1.0 (1)" at the end of Settings. Held for two seconds it shows the test screens, or hides them again.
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

/// "Timetable    4 classes ›": 54 pt high.
struct SettingsRow: View {
    var title: String
    var value = ""
    var opens = true

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Side by side, or with very large text one under the other, so no word is cut in two.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 6))
        HStack(spacing: 6) {
            layout {
                Text(title).font(.figtree(.body)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !value.isEmpty {
                    Text(value)
                        .font(.figtree(size: 16, relativeTo: .callout))
                        .foregroundStyle(Theme.inkMute)
                        .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                }
            }
            if opens {
                SVGIcon.chevronRight.stroked(size: 16, lineWidth: 2.2).foregroundStyle(Theme.inkMute)
            }
        }
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Problems from `HealthCheck`. Location problems only exist while the Location setting is on;
/// with it off, only the signing-expiry warning can show here.
struct HealthBanner: View {
    var problems: [HealthCheck.Problem]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Your location needs a fix", systemImage: "exclamationmark.triangle.fill")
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
