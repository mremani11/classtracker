import Foundation
import Observation
import ClassDomain
import ClassSync

/// Picks which `SyncService` the app talks to and owns the Crew settings.
///
/// - Debug "Use fake data" on → AppDataModel shows the seeded history (no sync at all), in one of
///   the fake Crews (`fakeCrewID`).
/// - Firebase configured (plist in the build) and this phone is in at least one Crew →
///   `FirebaseSync`, one per Crew. Screens show one Crew at a time (`crews.selectedID`).
/// - Otherwise → my live sessions in a local `FakeSync` circle with fake friends (as in Step 2).
///
/// Creating or joining a Crew turns "Use fake data" off, so Home shows the real Crew at once.
@MainActor
@Observable
final class SyncProvider {
    static let shared = SyncProvider()

    enum Status: Equatable {
        /// This build has no GoogleService-Info.plist.
        case notSetUp
        case notInCircle
        /// In at least one Crew; this one is on screen.
        case inCircle(CircleMembership)
    }

    let isFirebaseConfigured: Bool
    /// My Crews (at most `CrewList.maxCrews`) and the one on screen.
    private(set) var crews: CrewList
    private(set) var displayName: String
    /// Fake data mode: the fake Crew on screen (nil = the first).
    private(set) var fakeCrewID: String?
    /// The latest snapshot of each of my Crews that is not on screen, from its light listener set
    /// (`CrewListenerPlan`): this week's summaries and photo posts, the group and its members. Live
    /// Crews only. Stage 4's Home lists them.
    private(set) var otherCrewSnapshots: [String: GroupSnapshot] = [:]

    private let store: CircleStore
    private let makeSync: (_ groupID: String, _ displayName: String, _ store: CircleStore) -> FirebaseSync
    @ObservationIgnored private var syncs: [String: FirebaseSync] = [:]
    @ObservationIgnored private var lightTasks: [String: Task<Void, Never>] = [:]

    init(isFirebaseConfigured: Bool = FirebaseBootstrap.isConfigured, store: CircleStore = CircleStore(),
         makeSync: @escaping (_ groupID: String, _ displayName: String, _ store: CircleStore) -> FirebaseSync = {
             FirebaseSync(groupID: $0, fallbackDisplayName: $1, store: $2)
         }) {
        self.isFirebaseConfigured = isFirebaseConfigured
        self.store = store
        self.makeSync = makeSync
        crews = store.crews
        displayName = store.displayName
    }

    /// The Crew on screen.
    var membership: CircleMembership? { crews.selected }

    /// Where photos shared before several Crews went (see `CircleStore.legacyGroupID`).
    var legacyGroupID: String? { store.legacyGroupID }

    var status: Status {
        guard isFirebaseConfigured else { return .notSetUp }
        if let membership { return .inCircle(membership) }
        return .notInCircle
    }

    var statusText: String {
        switch status {
        case .notSetUp: return "Sync not set up"
        case .notInCircle: return "Not in a Crew"
        case .inCircle(let m):
            let others = crews.crews.count - 1
            return others > 0 ? "\(m.groupName) + \(others) more" : m.groupName
        }
    }

    /// The Firebase sync for the Crew on screen, or nil (not configured / in no Crew): Home then
    /// falls back to `FakeSync` and the social screens say how to join.
    ///
    /// One instance per Crew, cached: Home (`AppDataModel`) and the social screens (`SocialModel`)
    /// both observe it, so the Crew has exactly one set of Firestore listeners (the full set).
    var firebaseSync: FirebaseSync? {
        guard let id = crews.selectedID else { return nil }
        return sync(for: id)
    }

    /// The sync of one of my Crews (nil: not mine, or no Firebase in this build), with the listener
    /// set the plan gives it: full when on screen, light otherwise.
    func sync(for groupID: String) -> FirebaseSync? {
        guard isFirebaseConfigured, crews.crew(groupID) != nil else { return nil }
        let sync: FirebaseSync
        if let cached = syncs[groupID] {
            sync = cached
        } else {
            sync = makeSync(groupID, displayName, store)
            syncs[groupID] = sync
        }
        sync.useListenerSet(groupID == crews.selectedID ? .full : .light)
        return sync
    }

    /// Every Crew's sync, the one on screen first. Attendance is published to all of them.
    var allSyncs: [FirebaseSync] {
        let selected = crews.selectedID
        let ids = crews.groupIDs.filter { $0 == selected } + crews.groupIDs.filter { $0 != selected }
        return ids.compactMap { sync(for: $0) }
    }

    // MARK: - Choosing the Crew on screen

    func select(_ groupID: String) {
        var list = crews
        list.select(groupID)
        guard list != crews else { return }
        crews = list
        store.crews = list
        applyListenerPlan()
        AppDataModel.shared.reload()
    }

    /// Fake data mode: shows another fake Crew.
    func selectFake(_ groupID: String) {
        guard fakeCrewID != groupID else { return }
        fakeCrewID = groupID
        AppDataModel.shared.reload()
    }

    /// Keeps a light listener set on every Crew not on screen (live only; none in fake data mode)
    /// and its latest snapshot in `otherCrewSnapshots`. Cheap to call often (AppDataModel.reload).
    func observeOtherCrews() {
        let others: Set<String> = (isFirebaseConfigured && !DataFlags.useFakeData)
            ? Set(crews.groupIDs.filter { $0 != crews.selectedID }) : []
        for (id, task) in lightTasks where !others.contains(id) {
            task.cancel()
            lightTasks[id] = nil
            otherCrewSnapshots[id] = nil
        }
        for id in others.sorted() where lightTasks[id] == nil {
            guard let sync = sync(for: id) else { continue }
            lightTasks[id] = Task { [weak self] in
                for await snap in await sync.observeGroup() {
                    guard let self, !Task.isCancelled else { return }
                    self.otherCrewSnapshots[id] = snap
                }
            }
        }
    }

    /// Full set for the Crew on screen, light for the others (`CrewListenerPlan`).
    private func applyListenerPlan() {
        let plan = CrewListenerPlan.sets(crewIDs: crews.groupIDs, selectedID: crews.selectedID)
        for (id, sync) in syncs { sync.useListenerSet(plan[id] ?? .light) }
        observeOtherCrews()
    }

    // MARK: - Crew actions (Settings → Your Crews)

    /// My name in every Crew.
    func saveDisplayName(_ raw: String) async throws {
        guard let name = CircleNames.displayName(raw) else { throw CircleError.invalidName }
        for id in crews.groupIDs { try await CircleService.setDisplayName(name, groupID: id) }
        displayName = name
        store.displayName = name
        AppDataModel.shared.reload()
    }

    func create(groupName: String) async throws {
        guard !crews.isFull else { throw CrewError.limitReached(CrewList.maxCrews) }
        let m = try await CircleService.create(groupName: groupName, displayName: displayName)
        try joined(m)
    }

    /// Joining a Crew I'm already in just shows it (even with the most Crews).
    func join(code: String) async throws {
        let normalized = InviteCode.normalize(code)
        if crews.isFull, !crews.crews.contains(where: { $0.inviteCode == normalized }) {
            throw CrewError.limitReached(CrewList.maxCrews)
        }
        let m = try await CircleService.join(code: code, displayName: displayName)
        try joined(m)
    }

    /// Leaves one Crew (default: the one on screen), quietly: my member doc goes, nothing is posted,
    /// and my other Crews don't change.
    func leave(_ groupID: String? = nil) async throws {
        guard let id = groupID ?? crews.selectedID, crews.crew(id) != nil else { return }
        try await CircleService.leave(groupID: id)
        if let uid = FirebaseIdentity.currentUID { store.clearLedger(groupID: id, memberID: uid) }
        var list = crews
        list.remove(id)
        crews = list
        store.crews = list
        syncs[id] = nil
        lightTasks[id]?.cancel()
        lightTasks[id] = nil
        otherCrewSnapshots[id] = nil
        applyListenerPlan()
        AppDataModel.shared.reload()
    }

    /// Members of the Crew on screen (Your Crews screen).
    func observeMembers() -> AsyncStream<[Member]>? {
        guard isFirebaseConfigured, let membership else { return nil }
        return CircleService.observeMembers(groupID: membership.groupID)
    }

    /// Sends my profile picture (nil: removes it) to every Crew I'm in.
    func pushProfilePicture(_ jpeg: Data?) {
        for sync in allSyncs {
            Task {
                do {
                    try await sync.setProfilePicture(jpeg)
                } catch {
                    TrackingLog.write("sync.picture_failed", ["group": sync.groupID, "err": "\(error)"])
                }
            }
        }
    }

    /// A new (or re-joined) Crew: saved, shown, and given my picture. The reload re-points Home and
    /// the feed at once.
    private func joined(_ m: CircleMembership) throws {
        var list = crews
        try list.add(m)
        crews = list
        store.crews = list
        DataFlags.useFakeData = false
        applyListenerPlan()
        if let picture = ProfilePictureStore.shared.data, let sync = sync(for: m.groupID) {
            Task { try? await sync.setProfilePicture(picture) }
        }
        AppDataModel.shared.reload()
    }
}
