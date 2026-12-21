import Foundation
import Observation
import ClassDomain
import ClassSync

/// Decides when last week's recap takes over the screen: on the first open after the week closed
/// (Sunday 11:59 pm), once per Crew and week, and only if somebody had a class counted. Home keeps a
/// way back to it. The rule itself is `RecapGate` (pure, tested).
@MainActor
@Observable
final class RecapCenter {
    static let shared = RecapCenter()

    /// The recap to show full screen, or nil.
    private(set) var takeover: Recap?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ groupID: String) -> String { "recap.seenWeekStart.\(groupID)" }

    /// Call when the circle's snapshot changes or the app comes to the foreground.
    func check(now: Date = .now) {
        let social = SocialModel.shared
        guard takeover == nil, social.inGroup, let groupID = social.snapshot?.group.id else { return }
        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: social.calendar)
        let seen = defaults.object(forKey: key(groupID)) as? Date
        guard let recap = social.recap(.week, containing: lastWeek.start, at: now),
              RecapGate.shouldShowTakeover(lastWeekStart: lastWeek.start, seenWeekStart: seen,
                                           hasActivity: recap.hasActivity) else { return }
        takeover = recap
    }

    /// The takeover was closed: don't show this week's again.
    func dismissTakeover() {
        if let recap = takeover, let groupID = SocialModel.shared.snapshot?.group.id {
            defaults.set(recap.interval.start, forKey: key(groupID))
        }
        takeover = nil
    }
}
