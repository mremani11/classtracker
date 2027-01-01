import Foundation
import Observation
import UIKit
import ClassDomain
import ClassSync

/// The social state of the Crew on screen for every social screen (Feed, the bet, Profile,
/// cancellations).
///
/// Screens read one `GroupSnapshot` (from `SyncService.observeGroup()`) and derive what they show
/// through its helpers (`feed(at:calendar:)`, `settings(at:)`, `cancellationStatus(_:at:)`).
/// Every write goes through the `SyncService` protocol, never a concrete
/// implementation, and comes back as the user-facing message of the rule it broke (or nil).
///
/// Which service:
/// - "Use fake data" on: one `FakeSync` per fake Crew (`SeedData.crews`, `DataFlags.fakeCrewCount` of
///   them), on the real clock, signed in as the seed's first member; the one on screen is
///   `SyncProvider.fakeCrewID`. Re-seeded when the day or the number of Crews changes.
/// - Off: `SocialModel.liveSync()`, the `FirebaseSync` of the Crew on screen (the same instance Home
///   observes, so the Crew has one set of Firestore listeners), or nil when Firebase isn't in the
///   build or this phone is in no Crew: the screens then say how to join one.
///
/// Several Crews: `crewChoices` / `selectCrew` switch the Crew on screen; a photo goes to the Crews
/// picked on the post screen (`publishPhoto(_:caption:song:to:)`); my profile picture goes to all.
///
/// **A Crew that isn't on screen** (stage 4's "All"), real or fake: read `crewSnapshots`, and pass its
/// id as `in:` to photos, selfies, reactions, comments and votes (left out: the Crew on screen). Its
/// reactions and comments are only loaded while `followConversations(in:)` runs; check
/// `GroupSnapshot.loaded` before showing "no comments". The bet is only for the Crew on screen.
@MainActor
@Observable
final class SocialModel {
    static let shared = SocialModel()

    /// The live service of the Crew on screen, or nil when in no Crew. `SyncProvider` caches one `FirebaseSync`
    /// per circle and AppDataModel observes that same instance, so both share its listeners
    /// (`SnapshotHub`). Replaceable for tests.
    static var liveSync: @MainActor () -> (any SyncService)? = { SyncProvider.shared.firebaseSync }

    /// Where my real Crews and the ones not on screen come from. Another one only in tests.
    @ObservationIgnored private let provider: SyncProvider

    init(provider: SyncProvider? = nil) { self.provider = provider ?? .shared }

    private(set) var snapshot: GroupSnapshot?
    /// Me, as the circle sees me (opt-out flag and pins included).
    private(set) var me: Member?
    private(set) var isFake = DataFlags.useFakeData
    /// Bumped whenever a snapshot arrives (lets views re-run time-based logic).
    private(set) var revision = 0

    @ObservationIgnored private var sync: (any SyncService)?
    @ObservationIgnored private var fake: (syncs: [String: FakeSync], crews: [CrewMembership], day: Date, count: Int)?
    /// Fake data mode: every fake Crew's state, as its `FakeSync` has it.
    private var fakeSnapshots: [String: GroupSnapshot] = [:]
    @ObservationIgnored private var fakeTasks: [Task<Void, Never>] = []
    /// Fake data mode: my photos posted in this run, each as Crew → photo id (real ones: `PhotoStore`).
    @ObservationIgnored private var fakeCopies: [[String: String]] = []
    /// Fake data mode: Crews that take this many seconds to answer and then fail, like a real one that
    /// can't be reached.
    @ObservationIgnored var unreachableFakeCrews: [String: Double] = [:]
    @ObservationIgnored private var observeTask: Task<Void, Never>?
    /// The Crew on screen still hasn't answered after a few seconds: what's shown of it is an older copy.
    private(set) var isLate = false
    @ObservationIgnored private var lateTask: Task<Void, Never>?
    /// How long an answer may take before the Board says so. A normal change of Crew is much quicker.
    @ObservationIgnored var patience: Duration = .seconds(4)
    @ObservationIgnored private var homeKey: HomeSocialOverlay.Key?
    @ObservationIgnored private var pushedPins = false
    /// Shared photos and selfies, the most recent ones: decoded, a photo is about 3.5 MB.
    @ObservationIgnored private let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 40
        return cache
    }()
    /// My own photos from the archive, for full-size views. A few: decoded, one can be 20 MB.
    @ObservationIgnored private let sharpImages: NSCache<NSString, SharpImage> = {
        let cache = NSCache<NSString, SharpImage>()
        cache.countLimit = 4
        return cache
    }()

    /// Where my own photos are. Replaceable for tests.
    @ObservationIgnored var myPhotos: PhotoStore = .shared

    private final class SharpImage {
        let image: UIImage
        /// The size asked for; the photo itself can be smaller.
        let maxPixels: Int
        init(_ image: UIImage, maxPixels: Int) {
            self.image = image
            self.maxPixels = maxPixels
        }
    }

    var calendar: Calendar { .current }

    /// True when I'm a member of a Crew whose state has arrived.
    var inGroup: Bool {
        guard let snapshot, let me else { return false }
        return snapshot.group.memberIDs.contains(me.id)
    }

    /// I'm in no Crew, or no longer in this one. A Crew that hasn't answered yet is not "no Crew".
    var hasNoCrew: Bool { selectedCrewID == nil || (snapshot != nil && !inGroup) }

    var circleName: String? { snapshot?.group.name }

    /// Display names by member id ("Alex" for me too: screens add "you" where it reads better).
    var names: [String: String] {
        Dictionary((snapshot?.members ?? []).map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
    }

    /// Also finds members of my other Crews.
    func name(_ memberID: String) -> String { member(memberID)?.displayName ?? "Someone" }

    // MARK: - Source

    /// Picks the service for the current mode; re-attaches only when it changed. Cheap: call it
    /// on every appearance (AppDataModel.reload does).
    func refresh(now: Date = .now) {
        let wantFake = DataFlags.useFakeData
        let next: (any SyncService)?
        if wantFake {
            let day = calendar.startOfDay(for: now)
            let count = DataFlags.fakeCrewCount
            if fake?.day != day || fake?.count != count {
                let calendar = self.calendar
                let seeds = SeedData.crews(now: now, calendar: calendar, count: count)
                    .map { $0.withFriendAway(now: now, calendar: calendar).withPhotosForTheReel(now: now, calendar: calendar) }
                var syncs: [String: FakeSync] = [:]
                for seed in seeds {
                    syncs[seed.group.id] = FakeSync(seed: seed, calendar: calendar, now: { Date() })
                }
                let crews = seeds.map { CrewMembership(groupID: $0.group.id, groupName: $0.group.name, inviteCode: "FAKE00") }
                stopFake()
                fake = (syncs, crews, day, count)
                fakeSnapshots = Dictionary(seeds.map { ($0.group.id, $0.snapshot) }, uniquingKeysWith: { a, _ in a })
                fakeTasks = syncs.map { id, sync in
                    Task { [weak self] in
                        for await snap in await sync.observeGroup() {
                            guard let self, !Task.isCancelled else { return }
                            self.fakeSnapshots[id] = snap
                        }
                    }
                }
            }
            next = shownFakeCrewID.flatMap { fake?.syncs[$0] }
        } else {
            stopFake()
            next = Self.liveSync()
        }
        isFake = wantFake
        if !Self.same(next, sync) { attach(next) }
    }

    private func stopFake() {
        guard fake != nil else { return }
        fakeTasks.forEach { $0.cancel() }
        fakeTasks = []
        fake = nil
        fakeSnapshots = [:]
        fakeCopies = []
    }

    /// The fake Crew on screen: the one picked, or the first (none picked, or it's no longer seeded).
    private var shownFakeCrewID: String? {
        guard let fake else { return nil }
        if let id = SyncProvider.shared.fakeCrewID, fake.syncs[id] != nil { return id }
        return fake.crews.first?.groupID
    }

    private static func same(_ a: (any SyncService)?, _ b: (any SyncService)?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return (x as AnyObject) === (y as AnyObject)
        default: return false
        }
    }

    private func attach(_ service: (any SyncService)?) {
        observeTask?.cancel()
        observeTask = nil
        lateTask?.cancel()
        lateTask = nil
        if isLate { isLate = false }
        sync = service
        // The Crew that leaves the screen stays readable (`crewSnapshots`) until its light set answers.
        if let snapshot, !isFake { provider.keep(snapshot) }
        snapshot = nil
        me = nil
        pushedPins = false
        images.removeAllObjects()
        sharpImages.removeAllObjects()
        guard let service else {
            didChange()
            return
        }
        let patience = self.patience
        lateTask = Task { [weak self] in
            try? await Task.sleep(for: patience)
            guard let self, !Task.isCancelled, self.snapshot == nil else { return }
            self.isLate = true
        }
        observeTask = Task { [weak self] in
            let member = try? await service.currentMember()
            for await snap in await service.observeGroup() {
                guard let self, !Task.isCancelled else { return }
                self.snapshot = snap
                if self.isLate { self.isLate = false }
                self.me = member.flatMap { snap.member($0.id) } ?? member
                self.revision += 1
                self.didChange()
            }
        }
    }

    /// Home depends on cancellations, opt-out flags and the season: reload it when they change.
    private func didChange() {
        let key = snapshot.map(HomeSocialOverlay.Key.init)
        if key != homeKey {
            homeKey = key
            AppDataModel.shared.reload()
        }
        if !pushedPins, inGroup {
            pushedPins = true
            Task { await syncPins() }
        }
        // My picture and worn badges in this Crew, sent again if an earlier write didn't land (once
        // per run).
        if !isFake, let snapshot {
            SyncProvider.shared.resendPictureIfNeeded(groupID: snapshot.group.id, snapshot: snapshot)
            SyncProvider.shared.resendWornBadgesIfNeeded(groupID: snapshot.group.id, snapshot: snapshot)
        }
        RecapCenter.shared.check()
    }

    /// For Home: the overlay when the Crew Home shows is the one on the social screens.
    func homeOverlay(groupID: String, at now: Date) -> HomeSocialOverlay? {
        guard let snapshot, snapshot.group.id == groupID else { return nil }
        return HomeSocialOverlay(snapshot: snapshot, at: now)
    }

    // MARK: - My Crews

    /// The Crews I can switch between (fake ones in fake data mode), in joining order.
    var crewChoices: [CrewMembership] {
        isFake ? (fake?.crews ?? []) : provider.crews.crews
    }

    /// The Crew on screen.
    var selectedCrewID: String? {
        isFake ? shownFakeCrewID : provider.crews.selectedID
    }

    /// Shows another of my Crews on Home, the feed and the bet.
    func selectCrew(_ groupID: String) {
        if isFake { SyncProvider.shared.selectFake(groupID) } else { SyncProvider.shared.select(groupID) }
    }

    /// The service of one of my Crews; nil: the one on screen.
    private func service(for groupID: String?) -> (any SyncService)? {
        guard let groupID else { return sync }
        if isFake { return fake?.syncs[groupID] }
        return provider.sync(for: groupID)
    }

    /// The latest state of every Crew I'm in, by Crew id, the one on screen included, with real and with
    /// fake data. A real Crew is missing until it has loaded, and the ones not on screen carry this
    /// week only (the one that has just come on screen too, until all of it is here): rank them with `Scoring.weeklyLeaderboard`, list with `feed(at:calendar:)`, and look
    /// at `GroupSnapshot.loaded` for the rest.
    var crewSnapshots: [String: GroupSnapshot] {
        if isFake { return fakeSnapshots }
        var all = provider.otherCrewSnapshots
        if let snapshot { all[snapshot.group.id] = snapshot }
        return all
    }

    /// Keeps a Crew's reactions and comments of this week loaded until the calling task is cancelled.
    /// Run it while its photos are being looked at: `.task(id: crewID) { await
    /// social.followConversations(in: crewID) }`. They show up in `crewSnapshots`. For the Crew on
    /// screen and in fake data mode they are always there and this just waits.
    func followConversations(in groupID: String) async {
        let live = isFake ? nil : SyncProvider.shared.sync(for: groupID)
        live?.holdConversations()
        defer { live?.releaseConversations() }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// The post screen's Crew choice: the last one used (default all Crews).
    func photoCrewChoice() -> PhotoCrewChoice {
        PhotoCrewChoice(crewIDs: crewChoices.map(\.groupID), remembered: CircleStore().lastPhotoCrews)
    }

    func rememberPhotoCrewChoice(_ choice: PhotoCrewChoice) {
        CircleStore().lastPhotoCrews = choice.remembered
    }

    // MARK: - Profile pictures

    /// A member's picture: mine from this phone, others' from the Crew on screen (or another of my
    /// Crews they're in). Nil = the silhouette.
    func profilePicture(_ memberID: String) -> Data? {
        if memberID == me?.id, let mine = ProfilePictureStore.shared.data { return mine }
        if let data = snapshot?.member(memberID)?.profilePicture { return data }
        return crewSnapshots.values.lazy.compactMap { $0.member(memberID)?.profilePicture }.first
    }

    /// Saves my picture (nil: removes it) and sends it to every Crew I'm in.
    func setProfilePicture(_ jpeg: Data?) {
        ProfilePictureStore.shared.set(jpeg)
        if isFake {
            let syncs: [FakeSync] = fake.map { Array($0.syncs.values) } ?? []
            for sync in syncs {
                Task { try? await sync.setProfilePicture(jpeg) }
            }
        } else {
            SyncProvider.shared.pushProfilePicture(jpeg)
        }
    }

    // MARK: - Badges (stage 8)

    /// The badges a member wears on their picture (at most 3, in their order): mine as chosen on this
    /// phone, others' from the Crew on screen (or another of my Crews they're in).
    func wornBadges(_ memberID: String) -> [BadgeKind] {
        if !isFake, memberID == me?.id, let mine = SyncProvider.shared.wornBadges { return mine }
        return member(memberID)?.wornBadges ?? []
    }

    /// Wears these badges (at most 3; empty: none) in every Crew I'm in. Offer only badges on my shelf:
    /// this checks the count, not that I earned them. Nil = done, otherwise the message to show.
    @discardableResult
    func setWornBadges(_ kinds: [BadgeKind]) -> String? {
        let worn: [BadgeKind]
        do {
            worn = try WornBadges.validate(kinds)
        } catch {
            return SocialErrorText.message(for: error)
        }
        if isFake {
            let syncs: [FakeSync] = fake.map { Array($0.syncs.values) } ?? []
            for sync in syncs {
                Task { try? await sync.setWornBadges(worn) }
            }
        } else {
            SyncProvider.shared.pushWornBadges(worn)
        }
        return nil
    }

    /// Shows a badge on my own photo post `itemID` of the Crew `groupID` (nil: the one on screen), and
    /// on the same photo in every other Crew that got it, also last week's. `position`: where I dragged
    /// it (nil: the default corner); a nil badge removes both. Nil = done, otherwise the message to show.
    func setPostBadge(_ badge: BadgeKind?, at position: BadgePosition? = nil, on itemID: String,
                      in groupID: String? = nil) async -> String? {
        let home = groupID ?? selectedCrewID
        if let message = await run(in: home, { try await $0.setPostBadge(badge, at: position, on: itemID) }) { return message }
        let copies = isFake
            ? fakeCopies.first { $0.values.contains { FeedItem.photoID($0) == itemID } } ?? [:]
            : CrewPhotoSharing.copies(ofItem: itemID, records: PhotoStore.shared.library.photos,
                                      legacyGroupID: SyncProvider.shared.legacyGroupID)
        for (id, photoID) in copies where id != home {
            await run(in: id) { try await $0.setPostBadge(badge, at: position, on: FeedItem.photoID(photoID)) }
        }
        return nil
    }

    // MARK: - Reading

    func feed(at now: Date) -> [FeedEntry] {
        snapshot?.feed(at: now, calendar: calendar).filter {
            if case .unknown = $0.item.kind { return false }
            return true
        } ?? []
    }

    func settings(at now: Date) -> GroupSettings? { snapshot?.settings(at: now) }

    // MARK: - The bet

    /// Current members who signed (in the bet now or from next Monday), in signing order.
    var signers: [String] { snapshot?.signers ?? [] }

    func signature(_ memberID: String) -> AgreementSignature? { snapshot?.signature(memberID) }

    func inTheBet(at now: Date) -> [String] { snapshot?.inTheBet(at: now) ?? [] }

    /// Whose acceptance a proposal needs (everyone in the bet, or every member).
    func voters(for proposal: SettingProposal) -> [String] { snapshot?.voters(for: proposal) ?? [] }

    // MARK: - Recaps

    /// A recap from the circle's snapshot. Season: the season in force at `date`, else the one Home
    /// shows (the fake-data sample included).
    func recap(_ period: RecapPeriod, containing date: Date, at now: Date = .now) -> Recap? {
        guard let snapshot else { return nil }
        let season = period == .season ? (snapshot.settings(at: date).season ?? AppDataModel.shared.stats?.season) : nil
        return snapshot.recap(period, containing: date, season: season, at: now, calendar: calendar)
    }

    /// From the Crew on screen, else from another of my Crews they're in.
    func member(_ id: String) -> Member? {
        snapshot?.member(id) ?? crewSnapshots.values.lazy.compactMap { $0.member(id) }.first
    }

    /// "Calculus II" for a photo post: from the member's session, else from my own archive.
    func photoCaption(memberID: String, photoID: String, sessionID: String?, in groupID: String? = nil) -> String {
        photoClass(memberID: memberID, photoID: photoID, sessionID: sessionID, in: groupID) ?? "In class"
    }

    /// The same, or nil when nothing on this phone says which class it was.
    func photoClass(memberID: String, photoID: String, sessionID: String?, in groupID: String? = nil) -> String? {
        let shown = groupID.map { crewSnapshots[$0] } ?? snapshot
        if let sessionID,
           let s = shown?.summaries.first(where: { $0.memberID == memberID && $0.id == sessionID }) {
            return s.classLabel
        }
        if let local = PhotoStore.shared.record(sharedPhotoID: photoID) { return local.className }
        if memberID == me?.id, let sessionID,
           let local = PhotoStore.shared.photos(forOccurrence: sessionID).first {
            return local.className
        }
        return nil
    }

    /// My own cancellation of a session, if I posted one.
    func myCancellation(sessionID: String) -> Cancellation? {
        guard let me else { return nil }
        return snapshot?.cancellations.first { $0.posterID == me.id && $0.sessionID == sessionID }
    }

    // MARK: - Writing (nil = done, otherwise the message to show; `in`: a Crew's id, nil = the one on screen)

    @discardableResult
    func run(in groupID: String? = nil,
             _ action: @escaping @Sendable (any SyncService) async throws -> Void) async -> String? {
        guard let service = service(for: groupID) else { return SocialErrorText.notInCircle }
        if isFake, let id = groupID ?? shownFakeCrewID, let seconds = unreachableFakeCrews[id] {
            try? await Task.sleep(for: .seconds(seconds))
            return SocialErrorText.message(for: URLError(.timedOut))
        }
        do {
            try await action(service)
            return nil
        } catch {
            TrackingLog.write("social.command_failed", ["group": groupID ?? "shown", "err": "\(error)"])
            return SyncTrouble.message(for: error, what: "social")
        }
    }

    /// `entry` is from that Crew's snapshot.
    func toggleReaction(_ emoji: String, on entry: FeedEntry, in groupID: String? = nil) async -> String? {
        // Also in a Crew that loaded before the one on screen did.
        guard let me = CrewScreens.myID else { return SocialErrorText.notInCircle }
        let itemID = entry.item.id
        if ReactionBarModel.tapRemoves(emoji, counts: entry.reactions, me: me) {
            return await run(in: groupID) { try await $0.unreact(emoji, from: itemID) }
        }
        return await run(in: groupID) { try await $0.react(emoji, to: itemID) }
    }

    func comment(_ text: String, on itemID: String, in groupID: String? = nil) async -> String? {
        await run(in: groupID) { _ = try await $0.comment(text, on: itemID) }
    }

    func reply(_ text: String, to commentID: String, in groupID: String? = nil) async -> String? {
        await run(in: groupID) { _ = try await $0.reply(text, to: commentID) }
    }

    func editComment(_ id: String, text: String, in groupID: String? = nil) async -> String? {
        await run(in: groupID) { try await $0.editComment(id, text: text) }
    }

    func deleteComment(_ id: String, in groupID: String? = nil) async -> String? {
        await run(in: groupID) { try await $0.deleteComment(id) }
    }

    func reportComment(_ id: String, in groupID: String? = nil) async -> String? {
        await run(in: groupID) { try await $0.reportComment(id) }
    }

    /// `strokes`: my finger signature when I haven't signed yet (write, sign, send), thinned here if
    /// it's too long. It goes on my signature, which this also makes; nil = date only.
    ///
    /// `seen`: I'm signing this as the Crew's first bet, and this is the text on my screen. Always pass it
    /// then, also without strokes: nil back means my signature is on exactly this text. If someone else is
    /// in the bet by now, nothing is stored and the message says so.
    func proposeAgreement(_ text: String, strokes: SignatureStrokes? = nil, seen: String? = nil) async -> String? {
        let fitted = strokes?.fitting()
        return await run { _ = try await $0.proposeAgreement(text, strokes: fitted, seen: seen) }
    }
    func proposeSeason(_ season: Season?) async -> String? { await run { _ = try await $0.proposeSeason(season) } }
    func accept(_ proposalID: String) async -> String? { await run { try await $0.acceptProposal(proposalID) } }
    func decline(_ proposalID: String) async -> String? { await run { try await $0.declineProposal(proposalID) } }
    /// `strokes`: the finger signature (stage 8), thinned here if it's too long; nil = date only. A
    /// signature never changes: with strokes, signing again says so.
    ///
    /// `seen`: the text on my screen (`Bet.paper`); always pass it. If my signature would be for another
    /// bet by now, nothing is stored and the message says so.
    func signAgreement(strokes: SignatureStrokes? = nil, seen: String? = nil) async -> String? {
        let fitted = strokes?.fitting()
        return await run { try await $0.signAgreement(strokes: fitted, seen: seen) }
    }

    /// Also nil when that Crew had it already: this phone may not have heard yet.
    func postCancellation(_ request: CancellationRequest, in groupID: String? = nil) async -> String? {
        await run(in: groupID) {
            do { _ = try await $0.postCancellation(request) } catch SocialError.duplicateCancellation {}
        }
    }

    func challenge(_ cancellationID: String, reason: String?, in groupID: String? = nil) async -> String? {
        await run(in: groupID) { try await $0.challengeCancellation(cancellationID, reason: reason) }
    }

    func vote(_ cancellationID: String, keep: Bool, in groupID: String? = nil) async -> String? {
        await run(in: groupID) { try await $0.voteOnCancellation(cancellationID, keep: keep) }
    }

    /// A test class's photo and cancellation stay on this phone, like its result (`CrewFanout.withoutTests`).
    func staysHere(_ occurrenceID: String) -> Bool {
        !isFake && !DataFlags.sendsTestClasses
            && SessionAdapter.isTestClass(occurrenceID: occurrenceID, schedule: TrackingEngine.shared.schedule)
    }

    // MARK: - Photos

    /// What posting a photo to several Crews did.
    struct PhotoPostResult {
        /// The Crews that got it.
        var posted: [String] = []
        /// Nil when every Crew got it; else what to show (partial when some did).
        var failure: String?
    }

    /// Posts a photo's share variant (up to 110 KB), with an optional one-line caption, to the feed of each
    /// Crew in `groupIDs` (and only those: the others learn only that I took one, `CrewFanout`). The
    /// photo's selfie, if it has one (`PhotoStore.add(_:occurrence:takenAt:selfie:)`), goes with it.
    ///
    /// Also right after the app opened from a reminder, or after changing Crew: a Crew that hasn't loaded gets it
    /// all the same. Its sync remembers the post on this phone until the server has it (`FirebaseSync.publishPhoto`).
    ///
    /// `song` goes to every one of them. A Crew whose server refuses songs gets the photo without it, which is known
    /// only later: `SongNotices`.
    func publishPhoto(_ record: PhotoRecord, caption: String? = nil, song: PostSong? = nil,
                      to groupIDs: [String]) async -> PhotoPostResult {
        guard !crewChoices.isEmpty else { return PhotoPostResult(failure: SocialErrorText.notInCircle) }
        guard !staysHere(record.occurrenceID) else { return PhotoPostResult(failure: SocialErrorText.testClass) }
        guard let data = myPhotos.data(for: record, variant: .share) else {
            return PhotoPostResult(failure: "The photo file is missing.")
        }
        let selfie = myPhotos.selfieData(for: record)
        var metadata = record.syncMetadata
        metadata.caption = caption
        metadata.song = song
        var result = PhotoPostResult()
        var failed: [(groupID: String, reason: String)] = []
        var copies: [String: String] = [:]
        for groupID in groupIDs {
            guard let service = service(for: groupID) else {
                failed.append((groupID: groupID, reason: "you’re not in that Crew any more."))
                continue
            }
            do {
                let id = try await service.publishPhoto(data, selfie: selfie, metadata: metadata)
                result.posted.append(groupID)
                copies[groupID] = id
                // Fake ids are in-memory only; remember real ones (for summaries and profile pins).
                if !isFake { myPhotos.markShared(record.id, photoID: id, groupID: groupID) }
                if let image = UIImage(data: data) { images.setObject(image, forKey: id as NSString) }
                TrackingLog.write("social.photo_posted", ["photo": id, "group": groupID, "bytes": data.count])
            } catch {
                TrackingLog.write("social.photo_post_failed", ["group": groupID, "err": "\(error)"])
                failed.append((groupID: groupID, reason: SyncTrouble.message(for: error, what: "photo")))
            }
        }
        if isFake, !copies.isEmpty { fakeCopies.append(copies) }
        if let first = failed.first {
            if groupIDs.count == 1 {
                result.failure = "Not posted: \(first.reason)"
            } else {
                let names = failed.map { f in crewChoices.first { $0.groupID == f.groupID }?.groupName ?? "a Crew" }
                let postedNames = result.posted.compactMap { id in crewChoices.first { $0.groupID == id }?.groupName }
                let notTo = "Not posted to \(names.joined(separator: ", ")): \(first.reason)"
                result.failure = postedNames.isEmpty ? notTo : "Posted to \(postedNames.joined(separator: ", ")). \(notTo)"
            }
        }
        // My summaries now carry the photo id in the Crews that got it.
        if !result.posted.isEmpty { AppDataModel.shared.reload() }
        return result
    }

    /// A photo of mine I may delete: where it's posted, and what to ask first.
    struct PhotoToDelete: Equatable {
        var copies: [PhotoDeletion.Copy]
        var message: String
    }

    /// Nil when none of my Crews has it. Only for my own photo: `story` as it's in this week's stories, `record`
    /// as it's in my archive, which also knows where an older one was posted.
    func photoToDelete(story: StoryPhoto?, record: PhotoRecord? = nil, now: Date = .now) -> PhotoToDelete? {
        let record = record ?? story.flatMap { PhotoStore.shared.record(sharedPhotoID: $0.photoID) }
        var found: [[String: String]] = []
        if let story {
            var posts: [String: String] = [:]
            for copy in story.copies {
                if case .photo(let photoID, _, _) = copy.item.kind { posts[copy.crewID] = photoID }
            }
            found.append(posts)
            if isFake { found += fakeCopies.filter { $0.values.contains(story.photoID) } }
        }
        if let record { found.append(CrewPhotoSharing.copies(of: record, legacyGroupID: SyncProvider.shared.legacyGroupID)) }
        let crews = crewChoices
        let copies = PhotoDeletion.copies(crewIDs: crews.map(\.groupID), found: found)
        guard !copies.isEmpty, let takenAt = story?.createdAt ?? record?.takenAt else { return nil }
        let having = Set(copies.map(\.crewID))
        let message = PhotoDeletion.message(crews: crews.filter { having.contains($0.groupID) }.map(\.groupName),
                                            keepsCopy: isFake || record != nil,
                                            isFromEarlierWeek: takenAt < Scoring.weekInterval(containing: now, calendar: calendar).start)
        return PhotoToDelete(copies: copies, message: message)
    }

    /// Deletes my photo from these Crews, each on its own: one that fails keeps it, and trying again only asks
    /// that one. My archive keeps the photo, so my classes count as before. Nil = done, otherwise the message
    /// to show.
    func deletePhoto(_ copies: [PhotoDeletion.Copy]) async -> String? {
        let names = Dictionary(crewChoices.map { ($0.groupID, $0.groupName) }, uniquingKeysWith: { a, _ in a })
        var deleted: [String] = []
        var failed: [(name: String, reason: String)] = []
        for copy in copies {
            let photoID = copy.photoID, name = names[copy.crewID] ?? "a Crew"
            if let reason = await run(in: copy.crewID, { try await $0.deletePhoto(photoID) }) {
                failed.append((name: name, reason: reason))
            } else {
                deleted.append(name)
                images.removeObject(forKey: photoID as NSString)
                sharpImages.removeObject(forKey: photoID as NSString)
                images.removeObject(forKey: "\(photoID)|selfie" as NSString)
            }
        }
        TrackingLog.write("social.photo_deleted", ["crews": deleted.count, "failed": failed.count])
        // My summaries now say "photo taken" there, and a pinned photo is no longer pinned.
        if !deleted.isEmpty {
            AppDataModel.shared.reload()
            await syncPins()
        }
        return PhotoDeletion.problem(deletedFrom: deleted, failed: failed)
    }

    /// The best one that can be drawn right now.
    func cachedImage(_ photoID: String) -> UIImage? {
        sharpImages.object(forKey: photoID as NSString)?.image ?? images.object(forKey: photoID as NSString)
    }

    /// While the sharp one of my own photo is read for a full-size view: the small copy on this phone, when
    /// nothing of it can be drawn yet. Nil for friends' photos, which have no other.
    func smallFirst(_ photoID: String) async -> UIImage? {
        guard cachedImage(photoID) == nil, let mine = myPhotos.record(sharedPhotoID: photoID),
              let image = await PhotoFiles.image(at: myPhotos.fileURL(for: mine, variant: .share)) else { return nil }
        images.setObject(image, forKey: photoID as NSString)
        return image
    }

    /// A shared photo of the Crew `groupID` (nil: the one on screen): from this phone when it's mine,
    /// else downloaded. Nil = draw a placeholder.
    ///
    /// `sharpUpTo`: for full-size views, the longest side in pixels the screen needs. My own photo then comes
    /// from the archive, which is sharper than what the Crew got. Left out (recaps, exports, small pictures):
    /// always the small shared copy.
    func image(_ photoID: String, in groupID: String? = nil, sharpUpTo maxPixels: Int? = nil) async -> UIImage? {
        if let maxPixels, let record = myPhotos.record(sharedPhotoID: photoID) {
            if let cached = sharpImages.object(forKey: photoID as NSString), cached.maxPixels >= maxPixels { return cached.image }
            // Read and decoded off the main thread, at the size needed.
            if let sharp = await PhotoFiles.image(at: myPhotos.fileURL(for: record, variant: .archive), maxPixels: maxPixels) {
                sharpImages.setObject(SharpImage(sharp, maxPixels: maxPixels), forKey: photoID as NSString)
                return sharp
            }
        }
        if let cached = images.object(forKey: photoID as NSString) { return cached }
        if let local = myPhotos.record(sharedPhotoID: photoID),
           let image = await PhotoFiles.image(at: myPhotos.fileURL(for: local, variant: .share)) {
            images.setObject(image, forKey: photoID as NSString)
            return image
        }
        guard let service = service(for: groupID), let data = try? await service.photoData(photoID),
              let image = await PhotoFiles.decoded(data) else { return nil }
        images.setObject(image, forKey: photoID as NSString)
        return image
    }

    /// A shared photo's selfie, for the rounded inset (stage 5), as the Crew `groupID` (nil: the one on
    /// screen) has it. Nil = it has none, also when I took one but the server refused it: my archive
    /// keeps it (`PhotoStore.selfieData(for:)`), the Crew doesn't see it.
    func selfie(_ photoID: String, in groupID: String? = nil) async -> UIImage? {
        let key = "\(photoID)|selfie"
        let mine = PhotoStore.shared.record(sharedPhotoID: photoID)
        // Mine can still lose its selfie while the app runs, so its image isn't kept here. Asking again is
        // cheap: the sync keeps the JPEG on this phone.
        if mine == nil, let cached = cachedImage(key) { return cached }
        let data = await Self.sharedSelfie(photoID, service: service(for: groupID),
                                           archived: { mine.flatMap { PhotoStore.shared.selfieData(for: $0) } })
        guard let data, let image = await PhotoFiles.decoded(data) else { return nil }
        if mine == nil { images.setObject(image, forKey: key as NSString) }
        return image
    }

    /// What the Crew has; my archive's copy only when that can't be told (offline and never loaded).
    static func sharedSelfie(_ photoID: String, service: (any SyncService)?, archived: () -> Data?) async -> Data? {
        guard let service else { return archived() }
        do { return try await service.selfieData(photoID) } catch { return archived() }
    }

    /// Sends my archive pins (photos posted to this Crew only) to my profile in the Crew on screen.
    /// Not in fake mode: the fake Crews' ids don't survive a relaunch.
    func syncPins() async {
        guard !isFake, inGroup, let me, let groupID = snapshot?.group.id else { return }
        let pins = PinSync.pins(from: PhotoStore.shared.library.photos, groupID: groupID,
                                legacyGroupID: SyncProvider.shared.legacyGroupID)
        guard pins != ProfilePins.normalised(me.pinnedPhotos) else { return }
        await run { try await $0.setPinnedPhotos(pins) }
    }

    /// Says one of my classes was cancelled, in every Crew I'm in that doesn't know yet. Nil = they all do,
    /// otherwise which Crew didn't get it, and why. Trying again only asks those.
    func postCancellationEverywhere(_ request: CancellationRequest) async -> String? {
        guard let me = CrewScreens.myID, !crewChoices.isEmpty else { return SocialErrorText.notInCircle }
        guard !staysHere(request.sessionID) else { return SocialErrorText.testClass }
        let crews = crewChoices
        let missing = CancellationPosting.crewsWithout(sessionID: request.sessionID, by: me, crewIDs: crews.map(\.groupID),
                                                       cancellations: crewSnapshots.mapValues(\.cancellations))
        // Together: a Crew that hasn't loaded may take a while to say so.
        let answers = await withTaskGroup(of: (id: String, problem: String?).self) { group -> [String: String] in
            for id in missing {
                group.addTask { @MainActor in (id, await self.postCancellation(request, in: id)) }
            }
            var out: [String: String] = [:]
            for await answer in group where answer.problem != nil { out[answer.id] = answer.problem }
            return out
        }
        TrackingLog.write("social.cancellation_posted", ["crews": missing.count, "failed": answers.count])
        AppDataModel.shared.reload()
        return CancellationPosting.problem(
            posted: crews.filter { answers[$0.groupID] == nil }.map(\.groupName),
            failed: crews.compactMap { crew in answers[crew.groupID].map { (name: crew.groupName, reason: $0) } })
    }

    // MARK: - Fake Crew helpers (fake data mode only)

    /// The fake Crews as they were seeded.
    func restartFakeCrews() {
        unreachableFakeCrews = [:]
        stopFake()
        AppDataModel.shared.reload()
    }

    /// Changes a fake Crew as if friends' phones had.
    func changeFakeCrew(_ groupID: String, _ change: @escaping @Sendable (inout GroupSnapshot) -> Void) async {
        guard let sync = fake?.syncs[groupID] else { return }
        await sync.simulateRemote(change)
        fakeSnapshots[groupID] = await sync.snapshot()
    }

    /// My fake classes in `interval` with their marks as they are now (`NotOnThisWeekStore.classes(in:)`).
    func fakeClasses(in interval: DateInterval, now: Date) -> [PlannedClass] {
        guard let state = shownFakeCrewID.flatMap({ fakeSnapshots[$0] }) ?? fakeSnapshots.values.first else { return [] }
        let id = me?.id ?? SeedData.meID
        let marked = state.notOnIDs(of: id)
        return SeedData.scheduledClasses(memberID: id, in: interval, now: now, calendar: calendar).map {
            var c = $0
            c.notOnThisWeek = marked.contains(c.id)
            return c
        }
    }

    /// Marks or unmarks one of my fake classes in every fake Crew, as a real mark reaches every real one
    /// (`NotOnThisWeekStore.set(_:for:)`).
    func setFakeNotOn(_ notOn: Bool, for occurrenceID: String, now: Date) async -> String? {
        guard let fake, let day = ClassOccurrence.day(ofID: occurrenceID),
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: day),
              let planned = fakeClasses(in: DateInterval(start: day, end: dayEnd), now: now).first(where: { $0.id == occurrenceID })
        else { return NotOnThisWeekStore.noSuchClass }
        guard planned.notOnThisWeek != notOn else { return nil }
        guard planned.canChangeNotOn(at: now) else { return NotOnThisWeekError.classEnded.message }
        let summary = planned.notOnSummary(memberID: me?.id ?? SeedData.meID, at: now)
        for (id, sync) in fake.syncs {
            if notOn { try? await sync.publish([summary]) } else { try? await sync.unpublish([occurrenceID]) }
            fakeSnapshots[id] = await sync.snapshot()
        }
        AppDataModel.shared.reload()
        return nil
    }

    /// Fake data: every fake friend in the bet accepts a proposal, so the whole flow can be tried alone.
    func fakeFriendsAccept(_ proposalID: String) async {
        guard isFake, let fake = sync as? FakeSync, let me, let proposal = snapshot?.proposal(proposalID) else { return }
        let others = voters(for: proposal).filter { $0 != me.id }
        let calendar = self.calendar
        await fake.simulateRemote { snap in
            for id in others {
                _ = try? snap.acceptProposal(proposalID, by: id, at: Date(), calendar: calendar)
            }
        }
    }
}
