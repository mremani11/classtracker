import SwiftUI
import SwiftData
import UIKit

/// Shows `content` with the timetable to work on, or that the timetable can't be opened.
struct TimetableGate<Content: View>: View {
    /// For a full screen cover, which can't be swiped away.
    var onClose: (() -> Void)?
    @ViewBuilder var content: () -> Content

    var body: some View {
        if let container = TimetableStore.shared.container {
            content().modelContainer(container)
        } else {
            TimetableUnavailableView(onClose: onClose)
        }
    }
}

/// The timetable can't be opened (docs/design/README.md, "Not designed yet": one plain sentence and one
/// button). It also tries again by itself when the app comes to the front or the phone is unlocked.
struct TimetableUnavailableView: View {
    var onClose: (() -> Void)?

    @Environment(\.scenePhase) private var scenePhase
    @State private var triedAgain = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text(triedAgain
                     ? "It still can’t be opened. Check that your iPhone has free space, restart it, then try again."
                     : "Your timetable can’t be opened right now, so it can’t be shown or changed.")
                    .font(.figtree(.body))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") {
                    if !TimetableStore.shared.retry() { triedAgain = true }
                }
                .buttonStyle(PrimaryButtonStyle())
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.background)
            .navigationTitle("Timetable")
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", action: onClose) }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { TimetableStore.shared.retry() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            TimetableStore.shared.retry()
        }
    }
}
