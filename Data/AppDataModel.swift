import Foundation
import Observation
import ClassDomain
import ClassSync

/// The data Home and the session screens show. Screens read this; they never touch CoreLocation,
/// the tracker's stores or sync directly.
///
/// Two sources, chosen with the Debug toggle "Use fake data":
/// - fake (default until friends week): a fully seeded history (`SeedData`), signed in as its first member;
/// - live: my sessions from the tracker (`VisitStore` + `Schedule`, via `SessionAdapter`), published
///   into a `FakeSync` circle whose other members come from `SeedData`.
/// Local resolutions (`ResolutionStore`) are applied to my sessions in both.
@MainActor
@Observable
final class AppDataModel {
    static let shared = AppDataModel()

    static let liveMember = Member(id: "me", displayName: "You")

    private(set) var stats: HomeStats?
    private(set) var isFake = DataFlags.useFakeData
    private(set) var group: FriendGroup?
    /// All my sessions (not just the recent ones), by occurrence id.
    private(set) var mySessions: [String: SessionSummary] = [:]
    private(set) var lastLoaded: Date = .now

    private var generation = 0
    private let resolutions: ResolutionStore

    init(resolutions: ResolutionStore = .shared) {
        self.resolutions = resolutions
    }

    func session(id: String) -> SessionSummary? { mySessions[id] }

    /// Recomputes everything. Cheap enough to call on every appearance.
    func reload(now: Date = .now) {
        generation += 1
        let token = generation
        let calendar = Calendar.current
        let seed = SeedData.generate(now: now, calendar: calendar)
        let saved = resolutions.all()
        isFake = DataFlags.useFakeData

        if isFake {
            let me = seed.members[0]
            let summaries = seed.summaries.map { s in
                s.memberID == me.id ? SessionAdapter.apply(saved[s.id], to: s) : s
            }
            publish(me: me, group: seed.group, members: seed.members, summaries: summaries,
                    terms: seed.terms, now: now, calendar: calendar)
            return
        }

        let me = Self.liveMember
        let schedule = TrackingEngine.shared.schedule
        let mine = SessionAdapter.summaries(records: Array(VisitStore.all().values), schedule: schedule,
                                            memberID: me.id, resolutions: saved,
                                            countTestClasses: DataFlags.countTestClasses)
        let seedMe = seed.members[0].id
        let friends = seed.members.filter { $0.id != seedMe }
        let members = [me] + friends
        var group = seed.group
        group.memberIDs = members.map(\.id)
        let sync = FakeSync(currentMember: me, group: group, members: members,
                            summaries: seed.summaries.filter { $0.memberID != seedMe })
        let terms = SessionAdapter.terms(for: schedule, calendar: calendar)

        Task { [weak self] in
            do {
                try await sync.publish(mine)
            } catch {
                TrackingLog.write("home.publish_failed", ["err": "\(error)"])
            }
            let snapshot = await sync.snapshot()
            guard let self, token == self.generation else { return }
            self.publish(me: me, group: snapshot.group, members: snapshot.members, summaries: snapshot.summaries,
                         terms: terms, now: now, calendar: calendar)
        }
    }

    private func publish(me: Member, group: FriendGroup, members: [Member], summaries: [SessionSummary],
                         terms: [TermRange], now: Date, calendar: Calendar) {
        self.group = group
        mySessions = Dictionary(summaries.filter { $0.memberID == me.id }.map { ($0.id, $0) },
                                uniquingKeysWith: { a, _ in a })
        stats = HomeStats.compute(me: me, members: members, summaries: summaries, terms: terms,
                                  now: now, calendar: calendar)
        lastLoaded = now
    }
}
