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
/// picked on the post screen (`publishPhoto(_:caption:to:)`); my profile picture goes to all.
@MainActor
@Observable
final class SocialModel {
    static let shared = SocialModel()

    /// The live service of the Crew on screen, or nil when in no Crew. `SyncProvider` caches one `FirebaseSync`
    /// per circle and AppDataModel observes that same instance, so both share its listeners
    /// (`SnapshotHub`). Replaceable for tests.
    static var liveSync: @MainActor () -> (any SyncService)? = { SyncProvider.shared.firebaseSync }

    private(set) var snapshot: GroupSnapshot?
    /// Me, as the circle sees me (opt-out flag and pins included).
    private(set) var me: Member?
    private(set) var isFake = DataFlags.useFakeData
    /// Bumped whenever a snapshot arrives (lets views re-run time-based logic).
    private(set) var revision = 0

    @ObservationIgnored private var sync: (any SyncService)?
    @ObservationIgnored private var fake: (syncs: [String: FakeSync], crews: [CrewMembership], day: Date, count: Int)?
    @ObservationIgnored private var observeTask: Task<Void, Never>?
    @ObservationIgnored private var homeKey: HomeSocialOverlay.Key?
    @ObservationIgnored private var pushedPins = false
    @ObservationIgnored private let images = NSCache<NSString, UIImage>()

    var calendar: Calendar { .current }

    /// True when I'm a member of a Crew whose state has arrived.
    var inGroup: Bool {
        guard let snapshot, let me else { return false }
        return snapshot.group.memberIDs.contains(me.id)
    }

    var circleName: String? { snapshot?.group.name }

    /// Display names by member id ("Alex" for me too: screens add "you" where it reads better).
    var names: [String: String] {
        Dictionary((snapshot?.members ?? []).map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
    }

    func name(_ memberID: String) -> String { names[memberID] ?? "Someone" }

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
                var syncs: [String: FakeSync] = [:]
                for seed in seeds {
                    syncs[seed.group.id] = FakeSync(seed: seed, calendar: calendar, now: { Date() })
                }
                let crews = seeds.map { CrewMembership(groupID: $0.group.id, groupName: $0.group.name, inviteCode: "FAKE00") }
                fake = (syncs, crews, day, count)
            }
            next = shownFakeCrewID.flatMap { fake?.syncs[$0] }
        } else {
            fake = nil
            next = Self.liveSync()
        }
        isFake = wantFake
        if !Self.same(next, sync) { attach(next) }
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
        sync = service
        snapshot = nil
        me = nil
        pushedPins = false
        images.removeAllObjects()
        guard let service else {
            didChange()
            return
        }
        observeTask = Task { [weak self] in
            let member = try? await service.currentMember()
            for await snap in await service.observeGroup() {
                guard let self, !Task.isCancelled else { return }
                self.snapshot = snap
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
        isFake ? (fake?.crews ?? []) : SyncProvider.shared.crews.crews
    }

    /// The Crew on screen.
    var selectedCrewID: String? {
        isFake ? shownFakeCrewID : SyncProvider.shared.crews.selectedID
    }

    /// Shows another of my Crews on Home, the feed and the bet.
    func selectCrew(_ groupID: String) {
        if isFake { SyncProvider.shared.selectFake(groupID) } else { SyncProvider.shared.select(groupID) }
    }

    /// The service of one of my Crews (posting a photo to several).
    private func service(for groupID: String) -> (any SyncService)? {
        if isFake { return fake?.syncs[groupID] }
        return SyncProvider.shared.sync(for: groupID)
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
        for snap in SyncProvider.shared.otherCrewSnapshots.values {
            if let data = snap.member(memberID)?.profilePicture { return data }
        }
        return nil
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
        if let member = snapshot?.member(memberID) { return member.wornBadges }
        for snap in SyncProvider.shared.otherCrewSnapshots.values {
            if let member = snap.member(memberID) { return member.wornBadges }
        }
        return []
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

    /// Shows a badge on my own photo post `itemID` in the Crew on screen (nil removes it), and on the
    /// same photo in my other Crews that got it. Nil = done, otherwise the message to show.
    func setPostBadge(_ badge: BadgeKind?, on itemID: String) async -> String? {
        if let message = await run({ try await $0.setPostBadge(badge, on: itemID) }) { return message }
        guard !isFake, let shown = snapshot?.group.id,
              let copies = PhotoStore.shared.library.photos.compactMap(\.sharedCrewPhotoIDs).first(where: { ids in
                  ids[shown].map { FeedItem.photoID($0) } == itemID
              }) else { return nil }
        for (groupID, photoID) in copies where groupID != shown {
            guard let service = service(for: groupID) else { continue }
            // Not waited for: a Crew that hasn't loaded yet would hold up the screen.
            Task {
                do {
                    try await service.setPostBadge(badge, on: FeedItem.photoID(photoID))
                } catch {
                    TrackingLog.write("social.post_badge_failed", ["group": groupID, "err": "\(error)"])
                }
            }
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

    func hasAgreement(at now: Date) -> Bool { snapshot?.hasAgreement(at: now) ?? false }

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

    func member(_ id: String) -> Member? { snapshot?.member(id) }

    /// "Calculus II" for a photo post: from the member's session, else from my own archive.
    func photoCaption(memberID: String, photoID: String, sessionID: String?) -> String {
        if let sessionID,
           let s = snapshot?.summaries.first(where: { $0.memberID == memberID && $0.id == sessionID }) {
            return s.classLabel
        }
        if let local = PhotoStore.shared.record(sharedPhotoID: photoID) { return local.className }
        if memberID == me?.id, let sessionID,
           let local = PhotoStore.shared.photos(forOccurrence: sessionID).first {
            return local.className
        }
        return "In class"
    }

    /// My own cancellation of a session, if I posted one.
    func myCancellation(sessionID: String) -> Cancellation? {
        guard let me else { return nil }
        return snapshot?.cancellations.first { $0.posterID == me.id && $0.sessionID == sessionID }
    }

    // MARK: - Writing (nil = done, otherwise the message to show)

    @discardableResult
    func run(_ action: @escaping @Sendable (any SyncService) async throws -> Void) async -> String? {
        guard let sync else { return SocialErrorText.notInCircle }
        do {
            try await action(sync)
            return nil
        } catch {
            TrackingLog.write("social.command_failed", ["err": "\(error)"])
            return SocialErrorText.message(for: error)
        }
    }

    func toggleReaction(_ emoji: String, on entry: FeedEntry) async -> String? {
        guard let me else { return SocialErrorText.notInCircle }
        let itemID = entry.item.id
        if ReactionBarModel.tapRemoves(emoji, counts: entry.reactions, me: me.id) {
            return await run { try await $0.unreact(emoji, from: itemID) }
        }
        return await run { try await $0.react(emoji, to: itemID) }
    }

    func comment(_ text: String, on itemID: String) async -> String? {
        await run { _ = try await $0.comment(text, on: itemID) }
    }

    func reply(_ text: String, to commentID: String) async -> String? {
        await run { _ = try await $0.reply(text, to: commentID) }
    }

    func editComment(_ id: String, text: String) async -> String? {
        await run { try await $0.editComment(id, text: text) }
    }

    func deleteComment(_ id: String) async -> String? { await run { try await $0.deleteComment(id) } }
    func reportComment(_ id: String) async -> String? { await run { try await $0.reportComment(id) } }

    func proposeAgreement(_ text: String) async -> String? { await run { _ = try await $0.proposeAgreement(text) } }
    func proposeSeason(_ season: Season?) async -> String? { await run { _ = try await $0.proposeSeason(season) } }
    func accept(_ proposalID: String) async -> String? { await run { try await $0.acceptProposal(proposalID) } }
    func decline(_ proposalID: String) async -> String? { await run { try await $0.declineProposal(proposalID) } }
    /// `strokes`: the finger signature (stage 8), thinned here if it's too long; nil = date only.
    func signAgreement(strokes: SignatureStrokes? = nil) async -> String? {
        let fitted = strokes?.fitting()
        return await run { try await $0.signAgreement(strokes: fitted) }
    }

    func postCancellation(_ request: CancellationRequest) async -> String? {
        await run { _ = try await $0.postCancellation(request) }
    }

    func challenge(_ cancellationID: String, reason: String?) async -> String? {
        await run { try await $0.challengeCancellation(cancellationID, reason: reason) }
    }

    func vote(_ cancellationID: String, keep: Bool) async -> String? {
        await run { try await $0.voteOnCancellation(cancellationID, keep: keep) }
    }

    // MARK: - Photos

    /// What posting a photo to several Crews did.
    struct PhotoPostResult {
        /// The Crews that got it.
        var posted: [String] = []
        /// Nil when every Crew got it; else what to show (partial when some did).
        var failure: String?
    }

    /// Posts a photo's ~60 KB share variant, with an optional one-line caption, to the feed of each
    /// Crew in `groupIDs` (and only those: the others learn only that I took one, `CrewFanout`). The
    /// photo's selfie, if it has one (`PhotoStore.add(_:occurrence:takenAt:selfie:)`), goes with it.
    func publishPhoto(_ record: PhotoRecord, caption: String? = nil, to groupIDs: [String]) async -> PhotoPostResult {
        guard sync != nil, inGroup else { return PhotoPostResult(failure: SocialErrorText.notInCircle) }
        guard let data = PhotoStore.shared.data(for: record, variant: .share) else {
            return PhotoPostResult(failure: "The photo file is missing.")
        }
        let selfie = PhotoStore.shared.selfieData(for: record)
        var metadata = record.syncMetadata
        metadata.caption = caption
        var result = PhotoPostResult()
        var failed: [(groupID: String, reason: String)] = []
        for groupID in groupIDs {
            guard let service = service(for: groupID) else {
                failed.append((groupID: groupID, reason: SocialErrorText.notInCircle))
                continue
            }
            do {
                let id = try await service.publishPhoto(data, selfie: selfie, metadata: metadata)
                result.posted.append(groupID)
                // Fake ids are in-memory only; remember real ones (for summaries and profile pins).
                if !isFake { PhotoStore.shared.markShared(record.id, photoID: id, groupID: groupID) }
                if let image = UIImage(data: data) { images.setObject(image, forKey: id as NSString) }
                TrackingLog.write("social.photo_posted", ["photo": id, "group": groupID, "bytes": data.count])
            } catch {
                TrackingLog.write("social.photo_post_failed", ["group": groupID, "err": "\(error)"])
                failed.append((groupID: groupID, reason: SocialErrorText.message(for: error)))
            }
        }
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

    func cachedImage(_ photoID: String) -> UIImage? { images.object(forKey: photoID as NSString) }

    /// A shared photo: from this phone when it's mine, else downloaded. Nil = draw a placeholder.
    func image(_ photoID: String) async -> UIImage? {
        if let cached = cachedImage(photoID) { return cached }
        if let local = PhotoStore.shared.record(sharedPhotoID: photoID),
           let image = PhotoStore.shared.thumbnail(for: local) {
            images.setObject(image, forKey: photoID as NSString)
            return image
        }
        guard let sync, let data = try? await sync.photoData(photoID), let image = UIImage(data: data) else { return nil }
        images.setObject(image, forKey: photoID as NSString)
        return image
    }

    /// A shared photo's selfie, for the rounded inset (stage 5): from this phone when it's mine, else
    /// downloaded with its photo. Nil = the photo has none.
    func selfie(_ photoID: String) async -> UIImage? {
        let key = "\(photoID)|selfie"
        if let cached = cachedImage(key) { return cached }
        var data = PhotoStore.shared.record(sharedPhotoID: photoID).flatMap { PhotoStore.shared.selfieData(for: $0) }
        if data == nil, let sync { data = try? await sync.selfieData(photoID) }
        guard let data, let image = UIImage(data: data) else { return nil }
        images.setObject(image, forKey: key as NSString)
        return image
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

    // MARK: - Fake Crew helpers (fake data mode only)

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
