import SwiftUI
import SwiftData
import UIKit
import UserNotifications
import ClassDomain

/// Settings (`docs/design/calm/settings-light.jpg`): five rows, and "More" for the rest (`MoreSettingsView`).
/// Everything about a Crew is on the Crew's page (`CircleView`). Location is off by default.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var locationOn = LocationSetting.isOn
    @State private var problems: [HealthCheck.Problem] = []
    /// Nil: the timetable can't be opened.
    @State private var classCount: Int? = 0
    @State private var remindersOn: Bool?
    /// iOS asked already: a tap on Reminders opens the iPhone's Settings.
    @State private var remindersOpenSettings = false
    @State private var songsOn = SongSound.shared.isOn
    @State private var showTimetable = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsTitle(title: "Settings") { dismiss() }
                if !problems.isEmpty {
                    HealthBanner(problems: problems)
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                SettingsCard {
                    NavigationLink { NameAndPhotoView().plainBack() } label: {
                        SettingsRow(title: "Name and picture", value: NameAndPhotoView.shownName, icon: .me)
                    }
                    Button { showTimetable = true } label: {
                        SettingsRow(title: "Timetable", value: timetableValue, icon: .calendar)
                    }
                    Button(action: reminders) {
                        SettingsRow(title: "Reminders", value: remindersOn.map { Self.onOff($0) } ?? "", icon: .reminders)
                    }
                    .accessibilityHint(remindersOpenSettings ? "Opens the iPhone’s Settings" : "")
                    NavigationLink { LocationSettingView().plainBack() } label: {
                        SettingsRow(title: "Location", value: Self.onOff(locationOn), icon: .location)
                    }
                    // A tap switches it, so there is no arrow to another page.
                    Button {
                        songsOn.toggle()
                        SongSound.shared.isOn = songsOn
                        Haptics.tap()
                    } label: {
                        SettingsRow(title: "Songs", value: Self.onOff(songsOn), icon: .songs, opens: false, showsLine: false)
                    }
                    .accessibilityAddTraits(.isToggle)
                    .accessibilityHint("Turns the songs in Stories on or off")
                    .accessibilityIdentifier("settings.songs")
                }
                SettingsCard {
                    NavigationLink { MoreSettingsView() } label: { SettingsRow(title: "More", icon: .more, showsLine: false) }
                        .accessibilityIdentifier("settings.more")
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
        .sheet(isPresented: $showTimetable, onDismiss: refresh) {
            // Swipe down to close: a button here would also sit on the class editor and drop its changes.
            TimetableTab().presentationDragIndicator(.visible)
        }
    }

    private static func onOff(_ isOn: Bool) -> String { isOn ? "On" : "Off" }

    private var timetableValue: String {
        guard let classCount else { return "Can’t be opened" }
        return classCount == 0 ? "None yet" : (classCount == 1 ? "1 class" : "\(classCount) classes")
    }

    /// iOS asks only once: after that they're changed in the iPhone's Settings.
    private func reminders() {
        Task {
            if await Reminders.canAsk() {
                await Reminders.ask()
                await readReminders()
            } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                await UIApplication.shared.open(url)
            }
        }
    }

    private func readReminders() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        remindersOn = status == .authorized
        remindersOpenSettings = status != .notDetermined
    }

    private func refresh() {
        TrackingEngine.shared.runHealthCheck()
        problems = HealthCheck.current.filter(\.isLocation)
        locationOn = LocationSetting.isOn
        songsOn = SongSound.shared.isOn
        TimetableStore.shared.retry()
        let classes = try? TimetableStore.container?.mainContext.fetch(FetchDescriptor<TimetableClass>())
        classCount = classes?.filter { $0.archivedAt == nil }.count
        Task { await readReminders() }
    }
}

// MARK: - Parts

/// The back arrow and the big title of Settings and "More".
struct SettingsTitle: View {
    var title: String
    var onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PlainIconButton(icon: .back, label: "Back", color: Theme.ink, action: onBack)
                .padding(.leading, -6)
            Text(title)
                .titleFont(.largeTitle)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 4)
    }
}

/// Rows with a line between them, on one card.
struct SettingsCard<Rows: View>: View {
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { rows }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
    }
}

/// "Timetable    5 classes ›": 56 pt high.
struct SettingsRow: View {
    var title: String
    var value = ""
    var icon: SVGIcon?
    var opens = true
    /// Not under the last one of a card.
    var showsLine = true

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Side by side, or with very large text one under the other, so no word is cut in two.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 12) {
            if let icon { icon.stroked(size: 21, lineWidth: icon.d == SVGIcon.more.d ? 2.8 : 2).foregroundStyle(Theme.inkSoft) }
            layout {
                Text(title)
                    .font(.figtree(size: 17, .medium, relativeTo: .body))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !value.isEmpty {
                    Text(value)
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.inkMute)
                        .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                }
            }
            if opens {
                SVGIcon.chevronRight.stroked(size: 17).foregroundStyle(Theme.inkMute)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if showsLine { Rectangle().fill(Theme.line).frame(height: 1) }
        }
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
