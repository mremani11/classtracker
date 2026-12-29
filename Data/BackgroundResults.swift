import UIKit

/// Sends results that were made while the app isn't on screen. That only happens with location on: iOS wakes the app,
/// or it's still running after a class. Without this a friend's phone would hear nothing until the app is opened, and
/// count a class I went to as missed after a day.
///
/// iOS gives about half a minute. What doesn't get out in time, or offline, stays in Firestore's queue on the phone and
/// goes the next time the app runs.
@MainActor
enum BackgroundResults {
    private static var isQueued = false

    /// Call when a class got its result. On screen the reload that follows sends it.
    static func made() {
        guard UIApplication.shared.applicationState == .background, !isQueued else { return }
        isQueued = true   // several at once go together
        let window = Window()
        window.task = UIApplication.shared.beginBackgroundTask(withName: "results.send") {
            MainActor.assumeIsolated { window.end() }   // iOS calls it on the main thread
        }
        Task {
            isQueued = false
            // Offline this waits, perhaps for long; a later result has its own.
            await AppDataModel.shared.sendResults()
            window.end()
        }
    }

    /// The time iOS gives for one of them.
    @MainActor
    private final class Window {
        var task = UIBackgroundTaskIdentifier.invalid

        func end() {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
    }
}
