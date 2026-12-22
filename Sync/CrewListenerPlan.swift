import Foundation
import ClassDomain

/// How much each Crew listens to (docs/firebase.md, "Reads"). Pure, so the
/// plan is unit-tested; `FirebaseSync` builds its Firestore queries from it.
///
/// - The Crew shown on screen gets the **full** set: everything Home, the feed, the bet and the
///   recaps need (nine listeners, as before several Crews).
/// - Every other Crew gets a **light** set: the group doc, members, and this week's summaries and
///   photo posts, enough for this week's rank, the gap and unseen photos. Ten Crews then cost
///   about one full set plus nine small ones, not ten full ones.
///
/// Selecting a Crew swaps its light set for the full one. The Crews shown just before keep their
/// full set for the run (`SyncProvider.keptFullSets`), so switching back reads only changes.
enum ListenerSet: String, Equatable, Sendable {
    case full, light
}

enum CrewListener: String, CaseIterable, Sendable {
    case group, members, summaries, cancellations, proposals, signatures, feed, reactions, comments
}

/// A listener's query: every doc, or docs whose `field` is ≥ `since`.
struct ListenerQuery: Equatable, Sendable {
    var listener: CrewListener
    var field: String?
    var since: Date?
}

enum CrewListenerPlan {
    /// Light sets reach back to this week's Monday 00:00 minus these two days, so friends a time
    /// zone or two away see the same week (as the full set's social window).
    static let lightWindowSlack: TimeInterval = FirestoreLayout.socialWindowSlack

    static func listeners(_ set: ListenerSet) -> [CrewListener] {
        switch set {
        case .full: return CrewListener.allCases
        case .light: return [.group, .members, .summaries, .feed]
        }
    }

    /// Which set each of my Crews gets: full for the one shown, light for the rest.
    static func sets(crewIDs: [String], selectedID: String?) -> [String: ListenerSet] {
        Dictionary(crewIDs.map { ($0, $0 == selectedID ? ListenerSet.full : .light) }, uniquingKeysWith: { a, _ in a })
    }

    /// Start of the light window: this week's Monday 00:00 (local) minus `lightWindowSlack`.
    static func lightWindowStart(now: Date, calendar: Calendar) -> Date {
        Scoring.weekInterval(containing: now, calendar: calendar).start.addingTimeInterval(-lightWindowSlack)
    }

    /// The queries for one Crew at `now`.
    static func queries(_ set: ListenerSet, now: Date, calendar: Calendar) -> [ListenerQuery] {
        let social = FirestoreLayout.socialWindowStart(now: now, calendar: calendar)
        let light = lightWindowStart(now: now, calendar: calendar)
        return listeners(set).map { listener in
            switch (set, listener) {
            case (.full, .feed), (.full, .reactions), (.full, .comments):
                return ListenerQuery(listener: listener, field: "createdAt", since: social)
            case (.light, .summaries):
                return ListenerQuery(listener: listener, field: "scheduledStart", since: light)
            case (.light, .feed):
                return ListenerQuery(listener: listener, field: "createdAt", since: light)
            default:
                return ListenerQuery(listener: listener, field: nil, since: nil)
            }
        }
    }
}
