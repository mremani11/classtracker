import Foundation
import Observation
import ClassDomain
import ClassSync

/// The data Home and the session screens show. Screens read this; they never touch CoreLocation,
/// the tracker's stores or sync directly.
///
/// Three sources. The Debug toggle "Use fake data" picks fake vs live; `SyncProvider` picks the live Crew:
/// - fake (default until friends week): a fully seeded history (`SeedData`, two Crews, or ten with
///   `DataFlags.fakeCrewCount`), signed in as its first member;
/// - live, in Firebase Crews: my sessions from the tracker (`VisitStore` + `Schedule`, via
///   `SessionAdapter`) published to every Crew through `FirebaseSync`; friends in the Crew on screen
///   come from one long-lived snapshot listener;
/// - live, no circle (or no Firebase in this build): my sessions published into a local `FakeSync`
///   circle whose other members come from `SeedData`.
/// Local resolutions (`ResolutionStore`) are applied to my sessions in both.
///
/// Season: in a circle, the group's (agreed through proposals, `SocialModel`); with no circle, the
/// one saved in `SeasonStore`. With fake data on and no season set, the seed's sample season is
/// shown (tagged as a sample) so all three leaderboards render.
///
/// Social overlay: the circle's standing cancellations, who is in the bet and season are applied in
/// `publish`, whatever the source, so Home always agrees with the feed.
@MainActor
@Observable
final class AppDataModel {
    static let shared = AppDataModel()

    static let liveMember = Member(id: "me", displayName: "You")

    private(set) var stats: HomeStats?
    private(set) var isFake = DataFlags.useFakeData
    /// `DataFlags.showsExamples`, as of the last reload.
    private(set) var showsExamples = DataFlags.showsExamples
    private(set) var group: FriendGroup?
    /// The season the user saved (nil = none set, even when a fake-data sample is shown).
    private(set) var savedSeason: Season?
    /// True when the season comes from the circle (agreed proposals), not this phone.
    private(set) var seasonIsGroupSetting = false
    /// My classes whose saved result can't be read: their week and month earn no badge.
    private(set) var lostClasses: [SessionSummary] = []
    /// All my sessions (not just the recent ones), by occurrence id.
    private(set) var mySessions: [String: SessionSummary] = [:]
    /// Whether a class that isn't in `mySessions` has no result, or just isn't known (yet).
    private(set) var results: ResultsState = .notLoaded
    private(set) var lastLoaded: Date = .now

    /// Which reload is the newest, and its turn to publish.
    private let reloads = ReloadQueue()
    /// Home's observer of the circle's one listener pipeline (`SyncProvider`'s cached `FirebaseSync`,
    /// shared with `SocialModel`); re-made only when that instance changes.
    private var observeTask: Task<Void, Never>?
    private var observedSync: FirebaseSync?
    private var latestSnapshot: GroupSnapshot?
    /// What the latest Firebase reload computed locally: me, my sessions, my terms.
    private var liveContext: (me: Member, mine: [SessionSummary], terms: [TermRange], results: ResultsState)?
    private let resolutions: ResolutionStore

    private let seasons: SeasonStore

    init(resolutions: ResolutionStore = .shared, seasons: SeasonStore = .shared) {
        self.resolutions = resolutions
        self.seasons = seasons
    }

    func session(id: String) -> SessionSummary? { mySessions[id] }

    /// Recomputes everything. Cheap enough to call on every appearance.
    func reload(now: Date = .now) {
        SocialModel.shared.refresh(now: now)
        let token = reloads.begin()
        let calendar = Calendar.current
        let saved = resolutions.all()
        let wasFake = isFake
        isFake = DataFlags.useFakeData
        if wasFake, !isFake { results = .notLoaded }   // `mySessions` still holds the made-up ones
        showsExamples = DataFlags.showsExamples
        savedSeason = seasons.get()

        let firebase = isFake ? nil : SyncProvider.shared.firebaseSync
        // A different Crew (or none): stop following the old one at once. Its sync has already
        // dropped to the light, this-week-only set, which must not drive Home's scores.
        if firebase == nil || (observedSync != nil && observedSync !== firebase) { stopObserving() }
        SyncProvider.shared.observeOtherCrews()
        SyncProvider.shared.settlePendingWritesAtLaunch()   // once; `RootView` does it on foreground

        if isFake {
            // Fake data has several Crews (`SeedData.crews`); show the one picked on screen.
            let fakeCrewID = SyncProvider.shared.fakeCrewID
            let crews = SeedData.crews(now: now, calendar: calendar, count: DataFlags.fakeCrewCount)
            let shown = (crews.first { $0.group.id == fakeCrewID } ?? crews[0]).withFriendAway(now: now, calendar: calendar)
            let me = shown.members[0]
            // The classes I marked "Not on this week", or put back on, since the fake data was seeded.
            let live = SocialModel.shared.crewSnapshots[shown.group.id]
            let seeded = live.map { SeedData.applyingNotOn(of: me.id, from: $0, to: shown.summaries) } ?? shown.summaries
            let summaries = seeded.map { s in
                s.memberID == me.id ? SessionAdapter.apply(saved[s.id], to: FakePreview.unanswered(s, now: now)) : s
            }
            publish(me: me, group: shown.group, members: shown.members, summaries: summaries,
                    terms: shown.terms, sampleSeason: shown.season,
                    classesLeft: SeedData.classesLeftThisWeek(memberID: me.id, now: now, calendar: calendar,
                                                              notOn: live?.notOnIDs(of: me.id)),
                    now: now, calendar: calendar)
            return
        }

        if let firebase {
            reloadFirebase(firebase, token: token, calendar: calendar)
            return
        }

        let schedule = TrackingEngine.shared.schedule
        let lostUntil = LostData.until(now: now)
        let records = Array(VisitStore.all().values)
        let results = ResultsState(loadedAt: now, lostUntil: lostUntil,
                                   unfinished: Set(records.filter { $0.status == .watching }.map(\.occurrenceID)))
        let seed = SeedData.generate(now: now, calendar: calendar)
        let me = Self.liveMember
        let mine = SessionAdapter.summaries(records: records, schedule: schedule,
                                            memberID: me.id, resolutions: saved,
                                            countTestClasses: DataFlags.countTestClasses,
                                            classPhotos: PhotoStore.shared.photos, lostUntil: lostUntil, now: now, calendar: calendar)
        let seedMe = seed.members[0].id
        let friends = seed.members.filter { $0.id != seedMe }
        let members = [me] + friends
        var group = seed.group
        group.memberIDs = members.map(\.id)
        let sync = FakeSync(currentMember: me, group: group, members: members,
                            summaries: seed.summaries.filter { $0.memberID != seedMe },
                            calendar: calendar, now: { now })
        let terms = SessionAdapter.terms(for: schedule, calendar: calendar)

        Task { [weak self] in
            do {
                try await sync.publish(mine)
            } catch {
                TrackingLog.write("home.publish_failed", ["err": "\(error)"])
            }
            let snapshot = await sync.snapshot()
            guard let self, self.reloads.isNewest(token) else { return }
            self.publish(me: me, group: snapshot.group, members: snapshot.members, summaries: snapshot.summaries,
                         terms: terms, sampleSeason: nil, results: results, now: now, calendar: calendar)
        }
    }

    /// Live data in my Crews: publish my changed sessions to every Crew (offline-first; each Crew
    /// gets a class photo's id there, only if one was posted there, `CrewFanout`), and keep one
    /// snapshot listener running on the Crew on screen (`sync`). Home updates on every snapshot.
    private func reloadFirebase(_ sync: FirebaseSync, token: Int, calendar: Calendar) {
        Task { [weak self] in
            let me: Member
            do {
                me = try await sync.currentMember()
            } catch {
                TrackingLog.write("sync.sign_in_failed", ["err": "\(error)"])
                return
            }
            // Only the newest reload publishes or withdraws, one at a time: an older one doesn't know a
            // mark made or undone since.
            guard let self else { return }
            var read: Mine?
            let isNewest = await self.reloads.run(token) {
                let mine = self.readMine(memberID: me.id, calendar: calendar)
                read = mine
                _ = await self.send(mine, calendar: calendar)
            }
            guard isNewest, let read else { return }
            // Not waited for: it can take a while.
            Task { for crew in read.crews { await crew.deleteOldPhotos(mine: read.photos[crew.groupID] ?? []) } }
            self.startObserving(sync)   // first: for a new Crew it clears `liveContext`
            self.liveContext = (me, read.sessions, read.terms, read.results)
            self.recomputeFromSnapshot(now: .now, calendar: calendar)
        }
    }

    /// My classes as saved on this phone, and the Crews they go to.
    private struct Mine {
        /// When they were read.
        var now: Date
        var sessions: [SessionSummary]
        /// As the Crews may get them: test classes are marked, also when they count on this phone.
        var sent: [SessionSummary]
        var crews: [FirebaseSync]
        var photos: [String: [CrewPhoto]]
        var terms: [TermRange]
        var results: ResultsState
        /// Without the timetable every mark looks undone.
        var knowsMarks: Bool
    }

    /// Call it when it's their turn to be sent, not before: a result can be made and sent while a reload still signs
    /// in, and what that reload had read earlier would take it back. The time is taken here too: iOS can freeze the app
    /// for days while a reload waits, and an old count would replace a newer one.
    private func readMine(memberID: String, calendar: Calendar) -> Mine {
        let now = Date.now
        let schedule = TrackingEngine.shared.schedule, records = Array(VisitStore.all().values)
        let classPhotos = PhotoStore.shared.photos, lostUntil = LostData.until(now: now)
        let crews = SyncProvider.shared.allSyncs, legacyGroupID = SyncProvider.shared.legacyGroupID
        let resolved = resolutions.all()
        func summaries(countTestClasses: Bool) -> [SessionSummary] {
            SessionAdapter.summaries(records: records, schedule: schedule, memberID: memberID, resolutions: resolved,
                                     countTestClasses: countTestClasses, classPhotos: classPhotos, lostUntil: lostUntil,
                                     now: now, calendar: calendar)
        }
        let counts = DataFlags.countTestClasses, sends = DataFlags.sendsTestClasses
        let sessions = summaries(countTestClasses: counts)
        let sent = counts == sends ? sessions : summaries(countTestClasses: sends)
        let photos = Dictionary(crews.map {
            ($0.groupID, CrewPhotoSharing.photos(in: $0.groupID, records: classPhotos, legacyGroupID: legacyGroupID))
        }, uniquingKeysWith: { a, _ in a })
        return Mine(now: now, sessions: sessions, sent: sent, crews: crews, photos: photos, terms: SessionAdapter.terms(for: schedule, calendar: calendar),
                    results: ResultsState(loadedAt: now, lostUntil: lostUntil,
                                          unfinished: Set(records.filter { $0.status == .watching }.map(\.occurrenceID))),
                    knowsMarks: !TrackingEngine.shared.isScheduleUnreadable)
    }

    /// Sends every Crew what changed about my classes, then how many are coming. That last part can wait for the
    /// network, so it goes on by itself: what is returned is only for whoever must know when it's done.
    private func send(_ mine: Mine, calendar: Calendar) async -> [Task<Void, Never>] {
        let now = mine.now
        let due = CrewFanout.due(mine.sent, at: now)
        let dueClasses = DueClasses.ofThisPhone(mine: mine.sent, now: now, calendar: calendar)
        let neededSince = DueClasses.neededSince(now, terms: mine.terms, calendar: calendar)
        var sharing: [Task<Void, Never>] = []
        for crew in mine.crews {
            do {
                let real = CrewFanout.withoutTests(due, known: try await crew.sentSummaries())
                try await crew.publish(CrewFanout.summaries(real, photos: mine.photos[crew.groupID] ?? []))
                if mine.knowsMarks { try await crew.withdrawUndoneNotOn(mine: mine.sent) }
                // After the results: it says that the days before it are settled.
                if let dueClasses {
                    crew.wantDue(dueClasses, neededSince: neededSince)
                    sharing.append(Task { await crew.shareWantedDue() })
                }
            } catch {
                TrackingLog.write("home.publish_failed", ["group": crew.groupID, "err": "\(error)"])
            }
        }
        return sharing
    }

    /// Only sends what changed about my classes, and returns once it has arrived. For when the app isn't on screen
    /// (`BackgroundResults`): it starts no listeners, which would read every Crew again. It takes its turn between the
    /// reloads and never stops or replaces one: an ordinary launch can look like the background too.
    func sendResults(calendar: Calendar = .current) async {
        guard !DataFlags.useFakeData, !TrackingEngine.shared.isSavedDataUnread else { return }
        // The list of Crews may have been read before the phone was first unlocked.
        SyncProvider.shared.readSavedAgain(startsListening: false)
        guard let sync = SyncProvider.shared.firebaseSync, let uid = try? await sync.identity() else { return }
        let sharing = await reloads.add {
            await self.send(self.readMine(memberID: uid, calendar: calendar), calendar: calendar)
        }
        for task in sharing { await task.value }
        await sync.waitUntilSent()   // one queue for all Crews
    }

    private func startObserving(_ sync: FirebaseSync) {
        guard observedSync !== sync else { return }
        stopObserving()
        observedSync = sync
        observeTask = Task { [weak self] in
            for await snapshot in await sync.observeGroup() {
                guard let self else { return }
                self.latestSnapshot = snapshot
                self.recomputeFromSnapshot(now: .now, calendar: .current)
            }
        }
    }

    private func stopObserving() {
        observeTask?.cancel()
        observeTask = nil
        observedSync = nil
        latestSnapshot = nil
        liveContext = nil
    }

    /// My sessions always come from this phone (so Home is right offline); everyone else's from the
    /// latest snapshot. Before the first snapshot arrives, Home shows just me.
    private func recomputeFromSnapshot(now: Date, calendar: Calendar) {
        guard let ctx = liveContext, !isFake else { return }
        let snap = latestSnapshot
        var members = snap?.members ?? []
        if !members.contains(where: { $0.id == ctx.me.id }) { members.insert(ctx.me, at: 0) }
        let others = (snap?.summaries ?? []).filter { $0.memberID != ctx.me.id }
        var group = snap?.group ?? FriendGroup(id: observedSync?.groupID ?? "circle",
                                               name: SyncProvider.shared.membership?.groupName ?? "Crew",
                                               memberIDs: [], agreement: "")
        group.memberIDs = members.map(\.id)
        publish(me: ctx.me, group: group, members: members, summaries: others + ctx.mine,
                terms: ctx.terms, sampleSeason: nil, results: ctx.results, now: now, calendar: calendar)
    }

    /// My timetable's classes this week that haven't ended yet (test classes only when they count).
    /// `counted`: the ones a photo already counts, so they aren't left.
    static func classesLeftThisWeek(schedule: Schedule, counted: Set<String> = [], now: Date, calendar: Calendar) -> Int {
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        let countTests = DataFlags.countTestClasses
        return schedule.occurrences(from: calendar.startOfDay(for: now), days: 7, calendar: calendar)
            .filter { $0.end > now && $0.start < week.end && (countTests || !$0.meeting.isTest) && !counted.contains($0.id) }
            .count
    }

    /// `sampleSeason` is shown only when no season is saved (fake data mode). `classesLeft` nil:
    /// counted from this phone's timetable.
    private func publish(me: Member, group: FriendGroup, members: [Member], summaries: [SessionSummary],
                         terms: [TermRange], sampleSeason: Season?, results: ResultsState = .complete, classesLeft: Int? = nil,
                         now: Date, calendar: Calendar) {
        let overlay = SocialModel.shared.homeOverlay(groupID: group.id, at: now)
        let summaries = overlay?.summaries(summaries) ?? summaries
        self.group = group
        mySessions = Dictionary(summaries.filter { $0.memberID == me.id }.map { ($0.id, $0) },
                                uniquingKeysWith: { a, _ in a })
        self.results = results
        seasonIsGroupSetting = overlay != nil
        let season = HomeSocialOverlay.season(groupSeason: overlay?.season, inGroup: overlay != nil,
                                              saved: savedSeason, sample: sampleSeason)
        let left = classesLeft ?? Self.classesLeftThisWeek(schedule: TrackingEngine.shared.schedule,
                                                           counted: Set(mySessions.values.filter(\.hasClassPhoto).map(\.id)),
                                                           now: now, calendar: calendar)
        let schedule = TrackingEngine.shared.schedule
        let lost = results.lostUntil == nil ? [] : SessionAdapter.lost(
            mine: Set(mySessions.keys), records: Array(VisitStore.all().values), schedule: schedule, addedAt: ResultBackfill.addedAt(),
            memberID: me.id, lostUntil: results.lostUntil, countTestClasses: DataFlags.countTestClasses, calendar: calendar)
        lostClasses = overlay?.summaries(lost) ?? lost
        stats = HomeStats.compute(me: me, members: members, summaries: summaries, terms: terms,
                                  season: season.season, seasonIsSample: season.isSample,
                                  inTheBet: overlay?.inTheBet ?? [], lost: lostClasses,
                                  hadBadges: lost.isEmpty ? [] : BadgeCenter.had(), classesLeft: left,
                                  now: now, calendar: calendar)
        lastLoaded = now
    }
}
