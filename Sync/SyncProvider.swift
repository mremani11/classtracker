import Foundation
import Observation
import ClassDomain
import ClassSync

/// Picks which `SyncService` the app talks to and owns the circle settings.
///
/// - Debug "Use fake data" on → AppDataModel shows the seeded history (no sync at all).
/// - Firebase configured (plist in the build) and this phone has joined a circle → `FirebaseSync`.
/// - Otherwise → my live sessions in a local `FakeSync` circle with fake friends (as in Step 2).
///
/// Creating or joining a circle turns "Use fake data" off, so Home shows the real circle at once.
@MainActor
@Observable
final class SyncProvider {
    static let shared = SyncProvider()

    enum Status: Equatable {
        /// This build has no GoogleService-Info.plist.
        case notSetUp
        case notInCircle
        case inCircle(CircleMembership)
    }

    let isFirebaseConfigured: Bool
    private(set) var membership: CircleMembership?
    private(set) var displayName: String
    private let store: CircleStore
    private var cachedSync: FirebaseSync?

    init(isFirebaseConfigured: Bool = FirebaseBootstrap.isConfigured, store: CircleStore = CircleStore()) {
        self.isFirebaseConfigured = isFirebaseConfigured
        self.store = store
        membership = store.membership
        displayName = store.displayName
    }

    var status: Status {
        guard isFirebaseConfigured else { return .notSetUp }
        if let membership { return .inCircle(membership) }
        return .notInCircle
    }

    var statusText: String {
        switch status {
        case .notSetUp: return "Sync not set up"
        case .notInCircle: return "Not in a circle"
        case .inCircle(let m): return m.groupName
        }
    }

    /// The Firebase sync for the joined circle, or nil (not configured / not joined): the caller then
    /// falls back to `FakeSync`.
    var firebaseSync: FirebaseSync? {
        guard isFirebaseConfigured, let membership else { return nil }
        if let cachedSync, cachedSync.groupID == membership.groupID { return cachedSync }
        let sync = FirebaseSync(groupID: membership.groupID, fallbackDisplayName: displayName, store: store)
        cachedSync = sync
        return sync
    }

    // MARK: - Circle actions (Settings → Your circle)

    func saveDisplayName(_ raw: String) async throws {
        guard let name = CircleNames.displayName(raw) else { throw CircleError.invalidName }
        if let membership { try await CircleService.setDisplayName(name, groupID: membership.groupID) }
        displayName = name
        store.displayName = name
        AppDataModel.shared.reload()
    }

    func create(groupName: String) async throws {
        let m = try await CircleService.create(groupName: groupName, displayName: displayName)
        joined(m)
    }

    func join(code: String) async throws {
        let m = try await CircleService.join(code: code, displayName: displayName)
        joined(m)
    }

    func leave() async throws {
        guard let membership else { return }
        try await CircleService.leave(groupID: membership.groupID)
        if let uid = FirebaseIdentity.currentUID { store.clearLedger(groupID: membership.groupID, memberID: uid) }
        self.membership = nil
        store.membership = nil
        cachedSync = nil
        AppDataModel.shared.reload()
    }

    func observeMembers() -> AsyncStream<[Member]>? {
        guard isFirebaseConfigured, let membership else { return nil }
        return CircleService.observeMembers(groupID: membership.groupID)
    }

    private func joined(_ m: CircleMembership) {
        membership = m
        store.membership = m
        cachedSync = nil
        DataFlags.useFakeData = false
        AppDataModel.shared.reload()
    }
}
