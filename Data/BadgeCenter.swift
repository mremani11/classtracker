import Foundation
import Observation
import ClassDomain
import ClassSync

/// Which new badges get their moment: the first of a kind the full screen ("New badge"), one I had already a
/// small card with the new count. The rule is `BadgeShelf.newOnes` (pure, tested); this remembers on the
/// phone which badges were already on the shelf.
///
/// It comes by itself, so only when nothing else is on screen (`ScreenTurn`). A recap waiting on Home is no
/// reason to wait. If the camera has to open meanwhile, the badge hasn't been seen and comes back after.
@MainActor
@Observable
final class BadgeCenter {
    static let shared = BadgeCenter()

    /// The badges being celebrated right now; empty when nothing is.
    private(set) var showing: [ClassDomain.Badge] = []
    /// Earned again: one card for all of them, after the full screens (`againCard`).
    private var again: [BadgeShelf.Again] = []
    /// What the small card shows now; empty: no card.
    var againCard: [BadgeShelf.Again] { showing.isEmpty ? again : [] }
    /// It's time to look for new ones: once each time the app comes to the front, and when the recap or the
    /// camera was in the way.
    private(set) var isDue = true

    /// The badges on my shelf; nil while they aren't known: before the Crew on screen is all here a cancelled
    /// class still looks missed, and the count would be too low. Replaceable for tests.
    @ObservationIgnored var shelf: @MainActor () -> [ClassDomain.Badge]? = BadgeCenter.liveShelf

    static func liveShelf() -> [ClassDomain.Badge]? {
        let social = SocialModel.shared, home = AppDataModel.shared
        if !social.isFake, let crewID = social.selectedCrewID {
            guard social.snapshot?.loaded == .all, social.snapshot?.group.id == crewID, home.group?.id == crewID else { return nil }
        }
        return home.stats?.badges
    }

    private let defaults: UserDefaults
    @ObservationIgnored private var shownKey = ""
    @ObservationIgnored private var againWasSeen = false
    /// The look whose badges are on screen or waiting: it counts as done once they've all been seen.
    @ObservationIgnored private var openLook: (fake: Bool, crewID: String, at: Date, zone: String)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Real and fake badges are remembered apart.
    static func key(fake: Bool) -> String { fake ? "badges.seen.v1.fake" : "badges.seen.v1" }

    /// When it last looked, by Crew ("": without one), and in which time zone.
    static func lookedKey(fake: Bool) -> String { key(fake: fake) + ".looked" }
    static func zoneKey(fake: Bool) -> String { key(fake: fake) + ".zone" }

    func lookAgain() { if !isDue { isDue = true } }

    /// Looks for new badges on my shelf, if it's time and nothing is on screen; still `isDue` if not. The
    /// examples a new user sees have none.
    func look(now: Date = .now) {
        guard isDue, !DataFlags.showsExamples, ScreenTurn.current.isFreeForABadge, let badges = shelf() else { return }
        guard showing.isEmpty else {
            // Asked for, but nothing came up. Next time.
            showing = []
            return
        }
        RecapCenter.shared.giveUp()
        isDue = false
        let social = SocialModel.shared
        check(badges, fake: AppDataModel.shared.isFake, crewID: social.selectedCrewID ?? "",
              newestJoin: social.snapshot?.members.compactMap(\.joinedAt).max(), now: now)
    }

    /// The camera opens, or something I tapped: what's showing hasn't been seen and comes again after.
    func standAside() {
        guard !showing.isEmpty || !again.isEmpty else { return }
        let wasSeen = showing.isEmpty && againWasSeen
        showing = []
        again = []
        openLook = nil
        if !wasSeen { isDue = true }
    }

    func check(_ badges: [ClassDomain.Badge], fake: Bool, crewID: String = "", newestJoin: Date? = nil,
               zone: TimeZone = .current, now: Date) {
        let key = Self.key(fake: fake)
        let seen = defaults.stringArray(forKey: key).map(Set.init)
        shownKey = key
        let looked = looks(fake: fake)
        let lastZone = defaults.string(forKey: Self.zoneKey(fake: fake))
        let last = BadgeShelf.LastLook(inThisCrew: looked[crewID].map(Date.init(timeIntervalSince1970:)),
                                       anywhere: looked.values.max().map(Date.init(timeIntervalSince1970:)), newestJoin: newestJoin,
                                       inAnotherZone: lastZone.map { $0 != zone.identifier } ?? false)
        let new = BadgeShelf.newOnes(badges, seen: seen, last: last, at: now)
        showing = new.first
        again = new.again
        againWasSeen = false
        openLook = (fake, crewID, now, zone.identifier)
        // What gets a moment is remembered only once it has been seen (`finish`, `againCameUp`).
        let coming = Set(new.first.map(\.id) + new.again.map(\.id))
        remember(badges.filter { !coming.contains($0.id) })
        closeLook()
    }

    private func looks(fake: Bool) -> [String: Double] {
        defaults.dictionary(forKey: Self.lookedKey(fake: fake)) as? [String: Double] ?? [:]
    }

    private func closeLook() {
        guard let look = openLook, showing.isEmpty, again.isEmpty || againWasSeen else { return }
        openLook = nil
        var looked = looks(fake: look.fake)
        looked[look.crewID] = look.at.timeIntervalSince1970
        defaults.set(looked, forKey: Self.lookedKey(fake: look.fake))
        defaults.set(look.zone, forKey: Self.zoneKey(fake: look.fake))
    }

    /// The small card is on screen: seen.
    func againCameUp() {
        guard !againCard.isEmpty, !againWasSeen else { return }
        againWasSeen = true
        remember(again.map(\.badge))
        closeLook()
    }

    func putAgainAway() { if !again.isEmpty { again = [] } }

    /// Debug: my newest badge's moment, seen before or not; one with a photo of mine to put it on, if any.
    func showNewestAgain() {
        guard showing.isEmpty, let badges = AppDataModel.shared.stats?.badges.filter({ !$0.kind.isTeasing }) else { return }
        let social = SocialModel.shared
        let newest = badges.sorted { ($0.earnedAt, $0.id) > ($1.earnedAt, $1.id) }
        let withPhoto = newest.first { badge in
            guard let snapshot = social.snapshot, let me = social.me else { return false }
            return BadgeShelf.photo(for: badge, by: me.id, posts: snapshot.posts, sessions: snapshot.summaries,
                                    calendar: social.calendar) != nil
        }
        shownKey = Self.key(fake: AppDataModel.shared.isFake)
        showing = (withPhoto ?? newest.first).map { [$0] } ?? []
    }

    /// The moment was closed.
    func finish() {
        guard !showing.isEmpty else { return }
        remember(showing)
        showing = []
        closeLook()
    }

    private func remember(_ badges: [ClassDomain.Badge]) {
        let old = Set(defaults.stringArray(forKey: shownKey) ?? [])
        let all = old.union(badges.map(\.id))
        if all != old || defaults.object(forKey: shownKey) == nil { defaults.set(all.sorted(), forKey: shownKey) }
    }
}
