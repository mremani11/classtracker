import Foundation
import Observation
import ClassDomain

/// Asks once about class alerts, after a photo was sent (`AlertsTurn` decides when). Shown over the pages by
/// `asksAboutAlerts()`.
@MainActor
@Observable
final class AlertsQuestion {
    static let shared = AlertsQuestion()
    /// It was answered on this phone, also with "Not now", which iOS doesn't know about.
    static let askedKey = "alerts.asked"

    private(set) var turn = AlertsTurn()
    /// The last one shown. Kept here, so that it's still known when the pages under it are made again.
    @ObservationIgnored weak var sheet: AlertsSheetController?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let canAsk: @MainActor () async -> Bool

    init(defaults: UserDefaults = .standard, canAsk: @escaping @MainActor () async -> Bool = { await Reminders.canAsk() }) {
        self.defaults = defaults
        self.canAsk = canAsk
    }

    /// A Crew got a photo of mine.
    func photoSent() async {
        guard turn.photoSent(wasAsked: defaults.bool(forKey: Self.askedKey)) else { return }
        turn.checked(canAsk: await canAsk())
    }

    /// Comes up if nothing else is on screen; one that never appeared, or went with its window, comes the next time.
    func look(_ screen: ScreenTurn? = nil) {
        if turn.isSeen, sheet?.isThere != true { return standAside() }
        let screen = screen ?? .current
        change { $0.comeUp(on: screen) }
    }

    /// It's on screen.
    func cameUp() { change { $0.cameUp() } }

    /// Something more urgent closes it.
    func standAside() { change { $0.interrupted() } }

    /// A button, or swiped away. It was this opening's one full screen that nobody asked for (`OpeningTurn`).
    func answered() {
        guard change({ $0.answered() }) else { return }
        defaults.set(true, forKey: Self.askedKey)
        BadgeCenter.shared.sawAFullScreen()
    }

    /// Redraws only when something is really different.
    @discardableResult
    private func change<Result>(_ edit: (inout AlertsTurn) -> Result) -> Result {
        var next = turn
        let result = edit(&next)
        if next != turn { turn = next }
        return result
    }
}
