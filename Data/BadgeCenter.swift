import Foundation
import Observation
import ClassDomain
import ClassSync

/// Which new badges get their moment ("New badge", full screen). The rule is `BadgeShelf.toCelebrate`
/// (pure, tested); this remembers on the phone which badges were already on the shelf.
@MainActor
@Observable
final class BadgeCenter {
    static let shared = BadgeCenter()

    /// The badges being celebrated right now; empty when nothing is.
    private(set) var showing: [ClassDomain.Badge] = []

    private let defaults: UserDefaults
    @ObservationIgnored private var shownKey = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Real and fake badges are remembered apart.
    static func key(fake: Bool) -> String { fake ? "badges.seen.v1.fake" : "badges.seen.v1" }

    /// Looks for new badges on my shelf. Does nothing while the recap is on screen.
    func check(now: Date = .now) {
        let model = AppDataModel.shared
        guard showing.isEmpty, RecapCenter.shared.takeover == nil, let badges = model.stats?.badges else { return }
        check(badges, fake: model.isFake, now: now)
    }

    func check(_ badges: [ClassDomain.Badge], fake: Bool, now: Date) {
        let key = Self.key(fake: fake)
        let seen = defaults.stringArray(forKey: key).map(Set.init)
        shownKey = key
        showing = BadgeShelf.toCelebrate(badges, seen: seen, at: now)
        // Nothing to show: remember them all now. Otherwise only once they've been seen (`finish`).
        remember(showing.isEmpty ? badges : badges.filter { !showing.contains($0) })
    }

    /// The moment was closed.
    func finish() {
        remember(showing)
        showing = []
    }

    private func remember(_ badges: [ClassDomain.Badge]) {
        let old = Set(defaults.stringArray(forKey: shownKey) ?? [])
        let all = old.union(badges.map(\.id))
        if all != old || defaults.object(forKey: shownKey) == nil { defaults.set(all.sorted(), forKey: shownKey) }
    }
}
