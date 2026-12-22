import Foundation
import Observation
import ClassDomain
import ClassSync

/// Decides when last week's recap takes the top of Home: on the first open after the week closed
/// (Sunday 11:59 pm), until it was watched, once per Crew and week, and only if somebody had a class
/// counted. The rule itself is `RecapGate` (pure, tested).
@MainActor
@Observable
final class RecapCenter {
    static let shared = RecapCenter()

    /// The recap to show, or nil.
    private(set) var takeover: Recap?
    /// The Crew it is about.
    private(set) var takeoverCrewID: String?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ groupID: String) -> String { "recap.seenWeekStart.\(groupID)" }

    /// Call when the circle's snapshot changes or the app comes to the foreground.
    func check(now: Date = .now) {
        let social = SocialModel.shared
        guard social.inGroup, let groupID = social.snapshot?.group.id else { return }
        if takeoverCrewID != groupID { takeover = nil }   // another Crew is on screen now
        guard takeover == nil else { return }
        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: social.calendar)
        let seen = defaults.object(forKey: key(groupID)) as? Date
        guard let recap = social.recap(.week, containing: lastWeek.start, at: now),
              RecapGate.shouldShowTakeover(lastWeekStart: lastWeek.start, seenWeekStart: seen,
                                           hasActivity: recap.hasActivity) else { return }
        takeover = recap
        takeoverCrewID = groupID
    }

    /// It was watched: don't show this week's again.
    func dismissTakeover() {
        if let recap = takeover, let groupID = takeoverCrewID {
            defaults.set(recap.interval.start, forKey: key(groupID))
        }
        takeover = nil
        takeoverCrewID = nil
    }
}
