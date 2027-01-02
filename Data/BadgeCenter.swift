import Foundation
import Network
import Observation
import UIKit
import ClassDomain
import ClassSync

/// Which new badges get their moment: the first of a kind the full screen ("New badge"), one I had already a
/// small card with the new count. The rule is `BadgeShelf.newOnes` (pure, tested); this remembers on the
/// phone which badges were already on the shelf.
///
/// It comes by itself, so only when nothing else is on screen (`ScreenTurn`), after a recap that waits on Home, and at
/// most one full screen each time the app is opened (`OpeningTurn`, pure, tested). If the camera has to open meanwhile,
/// the badge hasn't been seen and comes back after. The same for Stories.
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
    /// camera was in the way. It stays so while a recap waits on Home.
    private(set) var isDue = true
    /// Goes up each time it's asked to look. The loop that looks starts again with it: `isDue` can go off and on
    /// before the screen redraws, which then sees no difference.
    private(set) var timesAsked = 0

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

    /// The Crew the shelf is worked out with. Replaceable for tests.
    struct ShelfCrew {
        /// "": none.
        var id = ""
        /// Another number whenever newer data came in.
        var version = 0
        var newestJoin: Date?
        /// A real one: the phone first gets what it had saved, maybe Friday's classes, and the server's answers after.
        var isLive = false
        /// There's a connection, so what has come in by the quiet moment is the server's.
        var isOnline = true
    }

    @ObservationIgnored var crew: @MainActor () -> ShelfCrew = BadgeCenter.liveCrew

    static func liveCrew() -> ShelfCrew {
        let social = SocialModel.shared
        return ShelfCrew(id: social.selectedCrewID ?? "", version: social.revision,
                         newestJoin: social.snapshot?.members.compactMap(\.joinedAt).max(),
                         isLive: !social.isFake && social.selectedCrewID != nil,
                         isOnline: connection.currentPath.status == .satisfied)
    }

    /// Last week's recap goes first. Replaceable for tests.
    @ObservationIgnored var recapWaits: @MainActor (Date) -> Bool = BadgeCenter.liveRecapWaits

    static func liveRecapWaits(at now: Date) -> Bool { RecapCenter.shared.goesFirst(at: now) }

    private static let connection: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: DispatchQueue(label: "badges.connection"))
        return monitor
    }()

    private let defaults: UserDefaults
    @ObservationIgnored private var settling = RecapSettling()
    @ObservationIgnored private var opening = OpeningTurn()
    @ObservationIgnored private var shownKey = ""
    @ObservationIgnored private var againWasSeen = false
    /// The look whose badges are on screen or waiting: it counts as done once they've all been seen.
    @ObservationIgnored private var openLook: (fake: Bool, crewID: String, at: Date, zone: String, isFresh: Bool)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        _ = Self.connection   // it needs a moment before it knows
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameBack() }
        }
    }

    /// Back from the background: what's in memory is as old as the saved copy, and there's room for one full screen again.
    func cameBack() {
        settling.restart()
        opening.openedAgain()
    }

    /// I watched the recap or answered the question about alerts: no badge comes straight after it.
    func sawAFullScreen() { opening.sawAFullScreen() }

    /// Real and fake badges are remembered apart.
    static func key(fake: Bool) -> String { fake ? "badges.seen.v1.fake" : "badges.seen.v1" }

    /// The ids of the real badges that were on my shelf before.
    static func had(in defaults: UserDefaults = .standard) -> Set<String> { Set(defaults.stringArray(forKey: key(fake: false)) ?? []) }

    /// When it last looked, by Crew ("": without one), and in which time zone.
    static func lookedKey(fake: Bool) -> String { key(fake: fake) + ".looked" }
    static func zoneKey(fake: Bool) -> String { key(fake: fake) + ".zone" }

    func lookAgain() {
        isDue = true
        timesAsked += 1
    }

    /// Looks for new badges on my shelf, if it's time, nothing is on screen and nothing newer is coming in
    /// (`RecapSettling`, as for the recap); still `isDue` if not. The examples a new user sees have none.
    func look(now: Date = .now) {
        guard isDue, !DataFlags.showsExamples, ScreenTurn.current.isFreeForABadge, let badges = shelf() else { return }
        guard showing.isEmpty else {
            // Asked for, but nothing came up. Next time.
            showing = []
            return
        }
        let crew = self.crew()
        if crew.isLive, settling.wait(crewID: crew.id, version: crew.version, at: now) != nil { return }
        guard opening.newBadges(recapWaits: recapWaits(now)) != nil else { return }
        RecapCenter.shared.giveUp()
        isDue = false
        check(badges, fake: AppDataModel.shared.isFake, crewID: crew.id, newestJoin: crew.newestJoin,
              isFresh: !crew.isLive || crew.isOnline, now: now)
    }

    /// The camera opens, Stories come in, or something I tapped: what's showing hasn't been seen and comes again after.
    func standAside() {
        guard !showing.isEmpty || !again.isEmpty else { return }
        let wasSeen = showing.isEmpty && againWasSeen
        showing = []
        again = []
        openLook = nil
        if !wasSeen { lookAgain() }
    }

    /// - Parameter isFresh: false without a connection: the badges are from what the phone had saved, so this
    ///   doesn't count as the last look, and what comes in later is still news.
    func check(_ badges: [ClassDomain.Badge], fake: Bool, crewID: String = "", newestJoin: Date? = nil, isFresh: Bool = true,
               zone: TimeZone = .current, now: Date) {
        let key = Self.key(fake: fake)
        let seen = defaults.stringArray(forKey: key).map(Set.init)
        shownKey = key
        let looked = looks(fake: fake)
        let lastZone = defaults.string(forKey: Self.zoneKey(fake: fake))
        let last = BadgeShelf.LastLook(inThisCrew: looked[crewID].map(Date.init(timeIntervalSince1970:)),
                                       anywhere: looked.values.max().map(Date.init(timeIntervalSince1970:)), newestJoin: newestJoin,
                                       inAnotherZone: lastZone.map { $0 != zone.identifier } ?? false)
        // Those there's no room for in this opening stay new and come in a later one.
        let room = opening.newBadges(recapWaits: false) ?? 0
        let new = BadgeShelf.newOnes(badges, seen: seen, last: last, fullScreens: room, at: now)
        showing = new.first
        again = new.again
        againWasSeen = false
        openLook = (fake, crewID, now, zone.identifier, isFresh && new.countsAsALook)
        // What gets a moment is remembered only once it has been seen (`finish`, `againCameUp`).
        remember(BadgeShelf.seenWithoutAMoment(badges, new: new, at: now))
        closeLook()
    }

    private func looks(fake: Bool) -> [String: Double] {
        defaults.dictionary(forKey: Self.lookedKey(fake: fake)) as? [String: Double] ?? [:]
    }

    private func closeLook() {
        guard let look = openLook, showing.isEmpty, again.isEmpty || againWasSeen else { return }
        openLook = nil
        guard look.isFresh else { return }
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
        opening.sawAFullScreen()
        closeLook()
    }

    private func remember(_ badges: [ClassDomain.Badge]) {
        let old = Set(defaults.stringArray(forKey: shownKey) ?? [])
        let all = old.union(badges.map(\.id))
        if all != old || defaults.object(forKey: shownKey) == nil { defaults.set(all.sorted(), forKey: shownKey) }
    }
}
