import SwiftUI
import SwiftData
import UIKit
import ClassDomain

/// Shows `content` with the timetable to work on, or that the timetable can't be opened.
struct TimetableGate<Content: View>: View {
    /// For a full screen cover, which can't be swiped away.
    var onClose: (() -> Void)?
    @ViewBuilder var content: () -> Content

    var body: some View {
        if TimetableStore.shared.cannotReadDayTimes {
            DayTimesUnreadableView(onClose: onClose)
        } else if let container = TimetableStore.shared.container {
            content().modelContainer(container)
                .questions {
                    $0.alert("Check your times", isPresented: Binding(get: { !TimetableStore.shared.timesNotFound.isEmpty },
                                                                      set: { if !$0 { TimetableStore.shared.timesNotFound = [] } })) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text(DayTimesText.notFound(TimetableStore.shared.timesNotFound))
                    }
                }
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

/// What is said about times that can't be read. `names`: the classes whose times the tracker can't tell either.
enum DayTimesText {
    static func notFound(_ names: [String]) -> String { "\(missing(names)) Check them." }

    private static func missing(_ names: [String]) -> String {
        "We couldn’t find the times of \(CancellationPosting.list(names))."
    }

    static func unreadable(_ names: [String]) -> String {
        let text = "Some of your classes have a different time on one day, and those times can’t be read right now."
        guard !names.isEmpty else { return "\(text) Your reminders and results still use the right ones." }
        return "\(text) The reminders of \(CancellationPosting.list(names)) may be at the wrong time. All others are right."
    }

    static func bringBack(_ names: [String]) -> String {
        let text = "Does it stay like this? Then bring the times back from your reminders. Only the rooms you gave to single days are lost."
        return names.isEmpty ? text : "\(text) \(missing(names)) Check them after that."
    }
}

/// The timetable is there, but not the times of days that differ from the rest of their class. Shown instead
/// of a timetable with wrong times; the tracker goes on with the right ones it has.
struct DayTimesUnreadableView: View {
    var onClose: (() -> Void)?

    /// Classes the tracker can't tell the times of either.
    var unknown: [String]?
    @State private var failed = false

    var body: some View {
        let unknown = self.unknown ?? TimetableStore.shared.namesWithoutTimes(in: TrackingEngine.shared.schedule)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(DayTimesText.unreadable(unknown))
                    Button("Try again") { TimetableStore.shared.retry() }
                        .buttonStyle(PrimaryButtonStyle())
                    Text(DayTimesText.bringBack(unknown))
                        .padding(.top, 8)
                    if failed { Text("That didn’t work. Nothing has changed. Try again in a moment.") }
                    Button("Bring the times back") {
                        failed = !TimetableStore.shared.restoreDayTimes(from: TrackingEngine.shared.schedule)
                    }
                    .buttonStyle(PillButtonStyle(fill: .clear, text: Theme.ink, border: Theme.line))
                }
                .font(.figtree(.body))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Theme.background)
            .navigationTitle("Timetable")
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", action: onClose) }
                }
            }
        }
    }
}
