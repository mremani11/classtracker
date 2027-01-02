import SwiftUI
import UIKit

/// The first time: two pages (`JoinFlowView`). No iPhone question is part of it: the camera's comes at the
/// first photo, the one about alerts after it (`AlertsQuestion`), the calendar's only for an import from it.
struct SetupView: View {
    static let doneKey = "setup.done"

    var onDone: () -> Void

    var body: some View { JoinFlowView(nil, onDone: onDone) }
}

/// What the app opens on.
enum FirstScreen: Equatable {
    case tabs, welcome
    /// Can't tell yet. Before the phone is first unlocked nothing saved can be read, and somebody who
    /// finished setup long ago looks new. A phone with the app on screen has been unlocked.
    case nothingYet

    static func decide(setupDone: Bool, wasOnScreen: Bool) -> FirstScreen {
        if setupDone { return .tabs }
        return wasOnScreen ? .welcome : .nothingYet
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
