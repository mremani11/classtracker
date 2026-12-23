import SwiftUI
import UserNotifications
import UIKit

/// One-time setup: notifications only, and even those can be skipped. Location is not part of
/// setup any more: it is an optional setting (Settings → Location, off by default).
struct SetupView: View {
    static let doneKey = "setup.done"

    var onDone: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var notifications: UNAuthorizationStatus = .notDetermined

    private var notificationsOK: Bool { notifications == .authorized }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("A photo in class is how a class counts. Tendance reminds you when each class starts, so you never miss the moment.")
                        .font(.figtree(.callout))
                }
                .cardRows()

                Section("Class reminders") {
                    StatusRow(title: "Notifications", ok: notificationsOK, detail: Self.describe(notifications))
                    if notifications == .notDetermined {
                        Button("Allow notifications") { requestNotifications() }
                    } else if !notificationsOK {
                        OpenSettingsButton()
                    }
                }
                .cardRows()

                Section {
                    Button {
                        onDone()
                    } label: {
                        Text(notificationsOK ? CrewInvite.setupContinue : CrewInvite.setupSkip)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("setup.continue")
                    .listRowBackground(Color.clear)
                } footer: {
                    Text("You can change this later in the iPhone's Settings.")
                }
            }
            .themedList()
            .navigationTitle("Setup")
        }
        .onAppear { Task { await refreshNotifications() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshNotifications() } }
        }
    }

    private func requestNotifications() {
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await refreshNotifications()
        }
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
