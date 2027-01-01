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
    /// The badges I chose to wear (stage 8), the same in every Crew; nil = never chosen on this phone.
    private(set) var wornBadges: [BadgeKind]?
    /// Fake data mode: the fake Crew on screen (nil = the first).
    private(set) var fakeCrewID: String?
    /// The latest snapshot of each of my Crews that is not on screen, from its light listener set
    /// (`CrewListenerPlan`): this week's summaries, photo posts and cancellations, the group and its
    /// members (`GroupSnapshot.loaded` says what is missing). Live Crews only: screens read
    /// `SocialModel.crewSnapshots`, which also covers the Crew on screen and the fake ones.
    ///
    /// A Crew that comes on screen keeps its copy here, and one that leaves it brings its last one (`keep`):
    /// something to show while the other listener set answers. Only to look at: what is signed or changed goes
    /// by `SocialModel.snapshot` and the Crew's own sync.
    private(set) var otherCrewSnapshots: [String: GroupSnapshot] = [:]

    /// A Crew whose answer was lost and that turned out to be there (`finishStartedCrew`), until the next one is
    /// made. A joining screen that is still open goes on with it.
    private(set) var finishedCrew: CircleMembership?
    /// Crews I was removed from and haven't been told about yet, oldest first.
    private(set) var removedFrom: [CrewRemoval]

    private let store: CircleStore
    private let makeCrew: (_ groupName: String, _ displayName: String, _ store: CircleStore) async throws -> CircleMembership
    private let hasArrived: (CrewStart) async -> Bool
    private let sendName: (_ groupID: String, _ name: String) -> Void
    private let makeSync: (_ groupID: String, _ displayName: String, _ store: CircleStore) -> FirebaseSync
    private let currentUID: () -> String?
    private let deleteMyThings: (_ exit: CrewExit, _ isWanted: @escaping @Sendable () async -> Bool) async -> Bool
    /// The waiting writes were checked in this run (`settlePendingWritesAtLaunch`).
    @ObservationIgnored private var settledInThisRun = false
    @ObservationIgnored private var syncs: [String: FirebaseSync] = [:]
    @ObservationIgnored private var lightTasks: [String: Task<Void, Never>] = [:]
    /// Crews shown earlier in this run, most recent last: they keep their full listener set
    /// (only changes are read), so switching back costs nothing. At most `keptFullSets`.
    @ObservationIgnored private var recentlyShown: [String] = []
    /// Crews were found while the app wasn't on screen (`readSavedAgain`).
    @ObservationIgnored private var hasCrewsToShow = false
    /// Picture pushes tried in this run, as "group|picture hash": a refused write (rules not pasted
    /// yet) is retried on the next launch, never in a loop.
    @ObservationIgnored private var pictureAttempts: Set<String> = []
    /// The same for worn badges, as "group|badges".
    @ObservationIgnored private var badgeAttempts: Set<String> = []

    /// Crews I'm leaving at this moment: finding myself off the list is no news then.
    @ObservationIgnored private var leaving: Set<String> = []
    /// Crews I left whose things are being deleted right now (`finishLeaving`).
    @ObservationIgnored private var finishing: Set<String> = []

    /// A Crew is being made right now (`create`).
    @ObservationIgnored private var isStarting = false

    /// Crews besides the one on screen that keep a full listener set (`recentlyShown`).
    static let keptFullSets = 2

    init(isFirebaseConfigured: Bool = FirebaseBootstrap.isConfigured, store: CircleStore = CircleStore(),
         currentUID: @escaping () -> String? = { FirebaseIdentity.currentUID },
         makeSync: @escaping (_ groupID: String, _ displayName: String, _ store: CircleStore) -> FirebaseSync = {
             FirebaseSync(groupID: $0, fallbackDisplayName: $1, store: $2)
         },
         makeCrew: @escaping (_ groupName: String, _ displayName: String, _ store: CircleStore) async throws -> CircleMembership = {
             try await CircleService.create(groupName: $0, displayName: $1, store: $2)
         },
         hasArrived: @escaping (CrewStart) async -> Bool = { await CircleService.hasArrived($0) },
         sendName: @escaping (_ groupID: String, _ name: String) -> Void = { CircleService.sendName($1, groupID: $0) },
         deleteMyThings: @escaping (_ exit: CrewExit, _ isWanted: @escaping @Sendable () async -> Bool) async -> Bool = {
             await CrewLeaving.run($0, isWanted: $1)
         }) {
        self.isFirebaseConfigured = isFirebaseConfigured
        self.store = store
        self.currentUID = currentUID
        self.makeSync = makeSync
        self.makeCrew = makeCrew
        self.hasArrived = hasArrived
        self.sendName = sendName
        self.deleteMyThings = deleteMyThings
        removedFrom = store.removedFrom
        crews = store.crews
        displayName = store.displayName
        wornBadges = store.wornBadges
    }

    /// Looks at what's saved again. It's read when the app starts, which can be before the phone was first
    /// unlocked: then nothing can be read and I seem to be in no Crew. Every change is saved at once, so
    /// what's saved is right whenever it differs. Called when the app comes to the front and before every
    /// change, so an empty-looking list is never saved over the real one. True when there were Crews to find.
    /// - Parameter startsListening: false while the app isn't on screen. The next call that may listen then answers
    ///   true, so that the screens hear of these Crews too.
    @discardableResult
    func readSavedAgain(startsListening: Bool = true) -> Bool {
        if displayName.isEmpty, !store.displayName.isEmpty { displayName = store.displayName }
        if wornBadges == nil, let saved = store.wornBadges { wornBadges = saved }
        if removedFrom != store.removedFrom { removedFrom = store.removedFrom }
        ProfilePictureStore.shared.readAgain()
        let saved = store.crews
        let isNews = !saved.crews.isEmpty && saved != crews
        if isNews {
            TrackingLog.write("crews.read_again", ["crews": saved.crews.count])
            crews = saved
        }
        guard startsListening else {
            if isNews { hasCrewsToShow = true }
            return isNews
        }
        guard isNews || hasCrewsToShow else { return false }
        hasCrewsToShow = false
        applyListenerPlan()
        return true
    }

    /// The Crew on screen.
    var membership: CircleMembership? { crews.selected }

    /// Where photos shared before several Crews went (see `CircleStore.legacyGroupID`).
    var legacyGroupID: String? { store.legacyGroupID }

    /// The Crews whose server hasn't answered yet about a photo of mine taken at this moment (by the second, as in
    /// Stories). It's on its way there, also when the app was closed before the archive heard that it was posted.
    func crewsAwaitingPhoto(takenAt: Date) -> Set<String> {
        guard isFirebaseConfigured, !DataFlags.useFakeData, let uid = currentUID() else { return [] }
        return Set(crews.groupIDs.filter { id in
            store.pending(groupID: id, memberID: uid).entries.contains {
                guard case .photo(let metadata, _) = $0.payload else { return false }
                return Int(metadata.takenAt.timeIntervalSince1970) == Int(takenAt.timeIntervalSince1970)
            }
        })
    }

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
            sync.onRemoved = { [weak self] id in await self?.wasRemoved(from: id) }
            sync.onInviteCode = { [weak self] id, code in await self?.tookCode(code, for: id) }
            syncs[groupID] = sync
        }
        sync.useListenerSet(listenerSet(for: groupID))
        return sync
    }

    /// Full for the Crew on screen and the ones shown recently in this run, light otherwise.
    private func listenerSet(for groupID: String) -> ListenerSet {
        groupID == crews.selectedID || recentlyShown.contains(groupID) ? .full : .light
    }

    /// Every Crew's sync, the one on screen first. Attendance is published to all of them.
    var allSyncs: [FirebaseSync] {
        let selected = crews.selectedID
        let ids = crews.groupIDs.filter { $0 == selected } + crews.groupIDs.filter { $0 != selected }
        return ids.compactMap { sync(for: $0) }
    }

    // MARK: - Choosing the Crew on screen

    func select(_ groupID: String) {
        readSavedAgain()
        var list = crews
        list.select(groupID)
        guard list != crews else { return }
        if let previous = crews.selectedID {
            recentlyShown.removeAll { $0 == previous || $0 == groupID }
            recentlyShown.append(previous)
            if recentlyShown.count > Self.keptFullSets { recentlyShown.removeFirst(recentlyShown.count - Self.keptFullSets) }
        }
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

    /// Keeps a listener set on every Crew not on screen (light, or full if shown recently; live only)
    /// and its latest snapshot in `otherCrewSnapshots`. In fake data mode every Crew's listeners
    /// are released. Cheap to call often (AppDataModel.reload).
    func observeOtherCrews() {
        let live = isFirebaseConfigured && !DataFlags.useFakeData
        let others: Set<String> = live ? Set(crews.groupIDs.filter { $0 != crews.selectedID }) : []
        for (id, task) in lightTasks where !others.contains(id) {
            task.cancel()
            lightTasks[id] = nil
        }
        let mine = otherCrewSnapshots.filter { live && crews.crew($0.key) != nil }
        if mine.count != otherCrewSnapshots.count { otherCrewSnapshots = mine }   // called often: no redraw for nothing
        if !live {
            // Nobody watches them now: remove their listeners and forget the instances.
            for sync in syncs.values { sync.stopListening() }
            syncs = [:]
            recentlyShown = []
            return
        }
        for id in others.sorted() where lightTasks[id] == nil {
            guard let sync = sync(for: id) else { continue }
            lightTasks[id] = Task { [weak self] in
                for await snap in await sync.observeGroup() {
                    guard let self, !Task.isCancelled else { return }
                    self.otherCrewSnapshots[id] = snap
                    self.resendPictureIfNeeded(groupID: id, snapshot: snap)
                    self.resendWornBadgesIfNeeded(groupID: id, snapshot: snap)
                }
            }
        }
    }

    /// The last state of a Crew that was on screen, until its light listener set has answered.
    func keep(_ snapshot: GroupSnapshot) {
        guard isFirebaseConfigured, !DataFlags.useFakeData, crews.crew(snapshot.group.id) != nil else { return }
        otherCrewSnapshots[snapshot.group.id] = snapshot
    }

    /// Photos, signatures and "Not on this week" flags the servers of my Crews hadn't answered yet when
    /// the app was closed: checked, and sent again if they were refused (`FirebaseSync.settlePending`).
    /// Call on foreground (and see `settlePendingWritesAtLaunch`); free when nothing waits, else one
    /// read per write.
    func settlePendingWrites() {
        guard isFirebaseConfigured, !DataFlags.useFakeData, let uid = currentUID() else { return }
        settledInThisRun = true
        finishLeaving()
        for id in crews.groupIDs where !store.pending(groupID: id, memberID: uid).isEmpty {
            guard let sync = sync(for: id) else { continue }
            Task { if await sync.settlePending() { AppDataModel.shared.reload() } }
        }
    }

    /// The launch check: `settlePendingWrites`, but only the first time in a run. Called with every
    /// reload, because the first one that has real data and a signed-in user is the launch.
    func settlePendingWritesAtLaunch() {
        if !settledInThisRun { settlePendingWrites() }
    }

    /// Full set for the Crew on screen (and the recently shown ones), light for the others
    /// (`CrewListenerPlan`).
    private func applyListenerPlan() {
        recentlyShown.removeAll { crews.crew($0) == nil || $0 == crews.selectedID }
        for (id, sync) in syncs { sync.useListenerSet(listenerSet(for: id)) }
        observeOtherCrews()
    }

    // MARK: - Crew actions (the joining screens, Settings → Your Crews)

    /// My name in every Crew.
    func saveDisplayName(_ raw: String) async throws {
        guard let name = CircleNames.displayName(raw) else { throw CircleError.invalidName }
        readSavedAgain()
        for id in crews.groupIDs { try await CircleService.setDisplayName(name, groupID: id) }
        displayName = name
        store.displayName = name
        AppDataModel.shared.reload()
    }

    @discardableResult
    func create(groupName: String) async throws -> CircleMembership {
        readSavedAgain()
        finishedCrew = nil   // before anything can refuse: the one found earlier must not get this name
        guard !crews.isFull else { throw CrewError.limitReached(CrewList.maxCrews) }
        isStarting = true
        defer { isStarting = false }
        // One is on its way already: it gets this name, also when it arrives after the app was closed.
        if let name = CircleNames.groupName(groupName), var start = store.crewStart, start.memberID == currentUID() {
            start.want(name)
            store.crewStart = start
        }
        let m = try await makeCrew(groupName, displayName, store)
        try joined(m)
        store.crewStart = nil
        return m
    }

    /// A Crew I started whose answer never came (offline, or the app was closed): if the server has it, I'm
    /// in it now. Called when the app comes to the front; free when there is none.
    @discardableResult
    func finishStartedCrew() async -> CircleMembership? {
        guard isFirebaseConfigured, !isStarting, let start = store.crewStart, start.memberID == currentUID(),
              await hasArrived(start), !isStarting, store.crewStart == start else { return nil }
        var crew = start.membership
        do {
            try joined(crew)
        } catch {
            return nil   // in the most Crews there can be: when I leave one
        }
        if let name = start.wantedName { crew = rename(crew, to: name) }
        store.crewStart = nil
        finishedCrew = crew
        return crew
    }

    /// Another name for a Crew I made. Shown at once; the server gets it when it can.
    func rename(_ crew: CircleMembership, to name: String) -> CircleMembership {
        readSavedAgain()
        var list = crews
        list.rename(crew.groupID, to: name)
        crews = list
        store.crews = list
        sendName(crew.groupID, name)
        var renamed = crew
        renamed.groupName = name
        if finishedCrew?.groupID == crew.groupID { finishedCrew = renamed }
        AppDataModel.shared.reload()
        return renamed
    }

    /// Checks a code before anything else is asked: the Crew it leads to when I'm in it already (it's shown
    /// then), nil for one I can join. Throws when there is none, or when I can't join any more.
    func crewIAmIn(code: String) async throws -> CircleMembership? {
        readSavedAgain()
        guard let normalized = InviteCode.normalize(code) else { throw CircleError.invalidCode }
        var mine = crews.crews.first { $0.inviteCode == normalized }
        if mine == nil {
            if crews.isFull { throw CrewError.limitReached(CrewList.maxCrews) }
            mine = crews.crew(try await CircleService.groupID(forCode: normalized))
        }
        if let mine {
            select(mine.groupID)
            syncs[mine.groupID]?.checkStillIn()   // typed again perhaps because I was removed
        }
        return mine
    }

    /// Joining a Crew I'm already in just shows it.
    @discardableResult
    func join(code: String) async throws -> CircleMembership {
        if let mine = try await crewIAmIn(code: code) { return mine }
        // I left it and my things there were still being deleted: that stops, unless I don't get in.
        // By the Crew the code leads to: it can have another code than when I left.
        var leadsTo: String?
        if !store.exits.isEmpty { leadsTo = try? await CircleService.groupID(forCode: code) }
        let stopped = store.exits.filter { $0.groupID == leadsTo || $0.inviteCode == InviteCode.normalize(code) }
        store.exits.removeAll { stopped.contains($0) }
        do {
            let m = try await CircleService.join(code: code, displayName: displayName)
            try joined(m)
            return m
        } catch {
            if !stopped.isEmpty {
                // As new ones: the run that was stopped may not have noticed yet.
                store.exits += stopped.map { exit in
                    var again = exit
                    again.leftAt = .now
                    return again
                }
                finishLeaving()
            }
            throw error
        }
    }

    /// Leaves one Crew (default: the one on screen), quietly: nothing is posted, and my other Crews don't change.
    /// - Parameter deletingMyThings: also delete what I put there (`CrewLeaving`). Then my member doc goes when that's
    ///   done; else right away, and my things stay, unseen.
    func leave(_ groupID: String? = nil, deletingMyThings: Bool = false) async throws {
        readSavedAgain()
        guard let id = groupID ?? crews.selectedID, let crew = crews.crew(id) else { return }
        leaving.insert(id)
        defer { leaving.remove(id) }
        if deletingMyThings {
            let uid = try await CircleService.signedIn(for: "leave")
            // First: from here on it will be finished, whatever happens.
            store.exits = store.exits.filter { $0.groupID != id }
                + [CrewExit(groupID: id, memberID: uid, inviteCode: crew.inviteCode, leftAt: .now)]
        } else {
            try await CircleService.leave(groupID: id)
        }
        await forget(id)
        if deletingMyThings { finishLeaving() }
    }

    /// Deletes what I put in Crews I left or was removed from, where that isn't done yet. Called after leaving, at launch and on
    /// foreground; free when there is none.
    func finishLeaving() {
        guard isFirebaseConfigured, let uid = currentUID() else { return }
        for exit in store.exits where exit.memberID == uid && !finishing.contains(exit.groupID) {
            finishing.insert(exit.groupID)
            Task {
                let isDone = await deleteMyThings(exit) { [weak self] in await self?.isStillLeaving(exit) ?? false }
                finishing.remove(exit.groupID)
                if isDone { store.exits.removeAll { $0 == exit } }
                else if !store.exits.contains(exit) { finishLeaving() }   // joined again meanwhile, and maybe left again
            }
        }
    }

    private func isStillLeaving(_ exit: CrewExit) -> Bool { store.exits.contains(exit) }

    /// Whoever made the Crew took me off its list. The Crew leaves this phone; my photos and classes stay on it.
    func wasRemoved(from groupID: String) async {
        guard !leaving.contains(groupID), let crew = crews.crew(groupID), let uid = currentUID() else { return }
        TrackingLog.write("circle.was_removed", ["group": groupID])
        let exit = CrewExit(groupID: groupID, memberID: uid, inviteCode: crew.inviteCode, leftAt: .now)
        // Before the Crew goes, so that it's always said.
        store.removedFrom = removedFrom + [CrewRemoval(groupName: crew.groupName, exit: exit)]
        removedFrom = store.removedFrom
        await forget(groupID)
    }

    /// I've read that I'm no longer in the first of `removedFrom`.
    func readRemoval() {
        guard !removedFrom.isEmpty else { return }
        removedFrom.removeFirst()
        store.removedFrom = removedFrom
    }

    /// Deletes what I put in a Crew I was removed from. Not when I've joined it again.
    func deleteThings(after removal: CrewRemoval) {
        readSavedAgain()
        let exit = removal.exit
        guard crews.crew(exit.groupID) == nil else { return }
        store.exits = store.exits.filter { $0.groupID != exit.groupID } + [exit]
        finishLeaving()
    }

    /// Takes somebody off the list of one of my Crews, which also gives it another invite code. Only for whoever made it.
    func remove(_ memberID: String, from groupID: String) async throws {
        tookCode(try await CircleService.remove(memberID, groupID: groupID, known: savedCode(of: groupID)), for: groupID)
    }

    /// Another invite code for a Crew I made. Old invites stop working; nobody in it notices.
    func changeCode(of groupID: String) async throws {
        tookCode(try await CircleService.changeCode(groupID: groupID, known: savedCode(of: groupID)), for: groupID)
    }

    private func savedCode(of groupID: String) -> String { crews.crew(groupID)?.inviteCode ?? "" }

    /// The invite code a Crew has now: the one I changed it to, or the one its creator did (`FirebaseSync.onInviteCode`).
    func tookCode(_ code: String, for groupID: String) {
        guard InviteCode.normalize(code) == code, let known = crews.crew(groupID), known.inviteCode != code else { return }
        readSavedAgain()
        var list = crews
        list.setCode(groupID, to: code)
        crews = list
        store.crews = list
        if finishedCrew?.groupID == groupID { finishedCrew?.inviteCode = code }
    }

    /// This phone lets go of a Crew: its place in the list, its listeners and what was saved about it.
    private func forget(_ id: String) async {
        syncs[id]?.markLeft()   // first, so nothing it is settling right now is saved again
        if let uid = currentUID() {
            if let sync = syncs[id] {
                await sync.clearSaved(uid: uid)
            } else {
                store.clear(groupID: id, memberID: uid)
                SongNotices.shared.forget(crewID: id)
            }
        }
        var list = crews
        list.remove(id)
        crews = list
        store.crews = list
        syncs[id]?.stopListening()
        syncs[id] = nil
        lightTasks[id]?.cancel()
        lightTasks[id] = nil
        otherCrewSnapshots[id] = nil
        applyListenerPlan()
        AppDataModel.shared.reload()
    }

    /// Members of one of my Crews (default: the one on screen).
    /// `failed`: told when they can't be read.
    func observeMembers(of groupID: String? = nil,
                        failed: @escaping @MainActor (SyncProblem) -> Void = { _ in }) -> AsyncStream<[Member]>? {
        guard isFirebaseConfigured, let id = groupID ?? crews.selectedID else { return nil }
        return CircleService.observeMembers(groupID: id, failed: failed)
    }

    /// Sends my profile picture (nil: removes it) to every Crew I'm in.
    func pushProfilePicture(_ jpeg: Data?) {
        for sync in allSyncs { push(jpeg, to: sync) }
    }

    /// Called with each snapshot of a Crew: if my picture there isn't the one on this phone (e.g.
    /// the first write was refused because the rules weren't pasted yet), sends it again. Once per
    /// Crew and picture per run, so a write the server keeps refusing doesn't loop. Only sends a
    /// picture, never removes one: a phone without the file (reinstall) leaves the Crew's alone.
    func resendPictureIfNeeded(groupID: String, snapshot: GroupSnapshot) {
        guard isFirebaseConfigured, !DataFlags.useFakeData,
              let mine = ProfilePictureStore.shared.data,
              let uid = currentUID(),
              let member = snapshot.member(uid),
              member.profilePicture != mine,
              let sync = sync(for: groupID) else { return }
        let key = "\(groupID)|\(mine.hashValue)"
        guard !pictureAttempts.contains(key) else { return }
        pictureAttempts.insert(key)
        TrackingLog.write("sync.picture_resend", ["group": groupID])
        push(mine, to: sync)
    }

    private func push(_ jpeg: Data?, to sync: FirebaseSync) {
        if let jpeg { pictureAttempts.insert("\(sync.groupID)|\(jpeg.hashValue)") }
        Task {
            do {
                try await sync.setProfilePicture(jpeg)
            } catch {
                TrackingLog.write("sync.picture_failed", ["group": sync.groupID, "err": "\(error)"])
            }
        }
    }

    /// Remembers the badges I wear and sends them to every Crew I'm in (and to Crews I join later).
    /// Call `WornBadges.validate` first.
    func pushWornBadges(_ kinds: [BadgeKind]) {
        wornBadges = kinds
        store.wornBadges = kinds
        for sync in allSyncs { pushBadges(kinds, to: sync) }
    }

    /// Like `resendPictureIfNeeded`, for worn badges: sent again, once per run, if a Crew shows others
    /// than I chose (the first write was refused because the rules weren't pasted yet). A phone where
    /// none were ever chosen leaves the Crew's alone.
    func resendWornBadgesIfNeeded(groupID: String, snapshot: GroupSnapshot) {
        guard isFirebaseConfigured, !DataFlags.useFakeData,
              let mine = wornBadges,
              let uid = currentUID(),
              let member = snapshot.member(uid),
              member.wornBadges != mine,
              !badgeAttempts.contains(Self.badgeAttempt(mine, groupID)),
              let sync = sync(for: groupID) else { return }
        TrackingLog.write("sync.badges_resend", ["group": groupID])
        pushBadges(mine, to: sync)
    }

    private static func badgeAttempt(_ kinds: [BadgeKind], _ groupID: String) -> String {
        "\(groupID)|" + kinds.map(\.rawValue).joined(separator: ",")
    }

    private func pushBadges(_ kinds: [BadgeKind], to sync: FirebaseSync) {
        badgeAttempts.insert(Self.badgeAttempt(kinds, sync.groupID))
        Task {
            do {
                try await sync.setWornBadges(kinds)
            } catch {
                TrackingLog.write("sync.badges_failed", ["group": sync.groupID, "err": "\(error)"])
            }
        }
    }

    /// A new (or re-joined) Crew: saved, shown, and given my picture and worn badges. The reload
    /// re-points Home and the feed at once.
    func joined(_ m: CircleMembership) throws {
        readSavedAgain()
        var list = crews
        try list.add(m)
        crews = list
        store.crews = list
        DataFlags.useFakeData = false
        applyListenerPlan()
        if let picture = ProfilePictureStore.shared.data, let sync = sync(for: m.groupID) {
            push(picture, to: sync)
        }
        if let badges = wornBadges, !badges.isEmpty, let sync = sync(for: m.groupID) {
            pushBadges(badges, to: sync)
        }
        AppDataModel.shared.reload()
    }
}
