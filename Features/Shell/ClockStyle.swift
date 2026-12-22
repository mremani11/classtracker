import SwiftUI
import UIKit
import Observation

/// Whether the clock is over the dark photo at the top of a tab. Home and the Board report it while that
/// photo is under the clock (not scrolled away, no page pushed over it).
@MainActor
@Observable
final class ClockStyle {
    static let shared = ClockStyle()

    private var tabs: Set<TabRouter.Tab> = []

    var isOnPhoto: Bool { tabs.contains(TabRouter.shared.tab) }

    func set(_ isUnder: Bool, on tab: TabRouter.Tab) {
        if isUnder { tabs.insert(tab) } else { tabs.remove(tab) }
    }
}

/// The root of the window. A white clock over the photo; otherwise what goes with light or dark mode.
/// Screens that cover everything (Stories, the camera, sheets) decide for themselves.
final class ClockHostingController<Root: View>: UIHostingController<Root> {
    override var preferredStatusBarStyle: UIStatusBarStyle { ClockStyle.shared.isOnPhoto ? .lightContent : .default }
    override var childForStatusBarStyle: UIViewController? { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        follow()
    }

    private func follow() {
        withObservationTracking {
            _ = ClockStyle.shared.isOnPhoto
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.setNeedsStatusBarAppearanceUpdate()
                self?.follow()
            }
        }
    }
}

extension View {
    /// Put this on the photo at the top of a tab.
    func photoUnderClock(_ tab: TabRouter.Tab) -> some View { modifier(PhotoUnderClock(tab: tab)) }
}

private struct PhotoUnderClock: ViewModifier {
    var tab: TabRouter.Tab
    /// Still behind the clock, not scrolled past it.
    @State private var isAtTop = true

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geo in
                    Color.clear.onChange(of: geo.frame(in: .global).maxY > 44, initial: true) { _, now in
                        isAtTop = now
                        ClockStyle.shared.set(now, on: tab)
                    }
                }
            }
            .onAppear { ClockStyle.shared.set(isAtTop, on: tab) }
            .onDisappear { ClockStyle.shared.set(false, on: tab) }
    }
}
