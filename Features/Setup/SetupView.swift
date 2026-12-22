import SwiftUI
import CoreLocation
import UserNotifications
import UIKit

/// One-time setup: notifications, then When In Use, then Always. Also checks Precise Location and
/// Background App Refresh. Refuses to finish until all of them are on.
struct SetupView: View {
    static let doneKey = "setup.done"

    var onDone: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var notifications: UNAuthorizationStatus = .notDetermined
    @State private var location: CLAuthorizationStatus = .notDetermined
    @State private var precise = false
    @State private var backgroundRefresh = false

    private var notificationsOK: Bool { notifications == .authorized }
    private var alwaysOK: Bool { location == .authorizedAlways }
    private var allOK: Bool { notificationsOK && alwaysOK && precise && backgroundRefresh }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Tendance logs your classes from location, without you opening the app. It needs these four things on. Do them in order.")
                        .font(.figtree(.callout))
                }
                .cardRows()

                Section("1. Notifications") {
                    StatusRow(title: "Notifications", ok: notificationsOK, detail: Self.describe(notifications))
                    if notifications == .notDetermined {
                        Button("Allow notifications") { requestNotifications() }
                    } else if !notificationsOK {
                        OpenSettingsButton()
                    }
                }
                .cardRows()

                Section("2. Location: While Using, then Always") {
                    StatusRow(title: "Location", ok: alwaysOK, detail: Self.describe(location))
                    switch location {
                    case .notDetermined:
                        Button("Allow While Using the App") { TrackingEngine.shared.requestPermissionsDuringSetup() }
                    case .authorizedWhenInUse:
                        Button("Change to Always Allow") { TrackingEngine.shared.requestAlwaysUpgrade() }
                        Text("If no prompt appears, open Settings > Location and pick Always.")
                            .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                        OpenSettingsButton()
                    case .authorizedAlways:
                        EmptyView()
                    default:
                        OpenSettingsButton()
                    }
                }
                .cardRows()

                Section("3. Precise Location") {
                    StatusRow(title: "Precise Location", ok: precise, detail: precise ? "On" : "Off")
                    if !precise && location != .notDetermined {
                        Text("Settings > Location > turn on Precise Location.")
                            .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                        OpenSettingsButton()
                    }
                }
                .cardRows()

                Section("4. Background App Refresh") {
                    StatusRow(title: "Background App Refresh", ok: backgroundRefresh,
                              detail: backgroundRefresh ? "On" : "Off")
                    if !backgroundRefresh {
                        Text("Settings > Background App Refresh must be on (and Low Power Mode off).")
                            .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                        OpenSettingsButton()
                    }
                }
                .cardRows()

                Section {
                    Button {
                        refresh()
                        if allOK { onDone() }
                    } label: {
                        Text(allOK ? "Finish setup" : "Finish setup (turn everything on first)")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!allOK)
                }
                .cardRows()
            }
            .themedList()
            .navigationTitle("Setup")
            .refreshable { refresh() }
        }
        .onAppear { refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: TrackingEngine.authorizationChanged)) { _ in
            refresh()
        }
    }

    private func requestNotifications() {
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await refreshNotifications()
        }
    }

    private func refresh() {
        let engine = TrackingEngine.shared
        location = engine.authorizationStatus
        precise = engine.accuracyAuthorization == .fullAccuracy
        backgroundRefresh = UIApplication.shared.backgroundRefreshStatus == .available
        Task { await refreshNotifications() }
    }

    private func refreshNotifications() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notifications = settings.authorizationStatus
    }

    static func describe(_ s: UNAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "Allowed"
        case .denied: return "Denied: turn on in Settings"
        case .notDetermined: return "Not asked yet"
        case .provisional: return "Provisional (needs full)"
        case .ephemeral: return "Ephemeral"
        @unknown default: return "Unknown"
        }
    }

    static func describe(_ s: CLAuthorizationStatus) -> String {
        switch s {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "While Using (needs Always)"
        case .denied: return "Denied: turn on in Settings"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked yet"
        @unknown default: return "Unknown"
        }
    }
}

struct StatusRow: View {
    var title: String
    var ok: Bool
    var detail: String

    var body: some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? Theme.accentLine : Theme.inkMute)
            Text(title)
            Spacer()
            Text(detail).foregroundStyle(Theme.inkMute).font(.figtree(.footnote))
        }
    }
}

/// Opens this app's page in the Settings app.
struct OpenSettingsButton: View {
    var body: some View {
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }
}
