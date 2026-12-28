import XCTest
import FirebaseFirestore
import ClassDomain
import ClassSync
@testable import ClassTracker

/// `FirebaseSync` on the real Firebase SDK, offline: what a write refused while the app was closed
/// becomes at the next launch, a badge on an old photo, and commands in a Crew that isn't on screen.
/// "The server" is `ServerLookup`; a new `FirebaseSync` on the same store is a relaunch.
final class PendingWriteTests: XCTestCase {
    private let me = "uidA"
    private let now = Date(timeIntervalSince1970: 1_797_523_200)   // Thu 17 Dec 2026, 16:00 UTC
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let strokes = SignatureStrokes(strokes: [[.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.4)]])
    private let jpeg = Data(repeating: 3, count: 50_000), selfie = Data(repeating: 4, count: 15_000)

    private var db: Firestore!
    private var groupID = ""
    private var store: CircleStore!
    private var cache: SharedPhotoCache!

    override func setUp() async throws {
        db = try await FirestoreSelfTest.offlineFirestore()
        groupID = "selftest-\(UUID().uuidString)"
        let suite = "ct-tests-\(UUID().uuidString)"
        store = CircleStore(defaults: UserDefaults(suiteName: suite)!)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ct-\(UUID().uuidString)")
        cache = SharedPhotoCache(directory: dir)
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        write("", ["name": "Flat 4"])
        for (id, name) in [(me, "Alex"), ("uidB", "Sam")] { write("members/\(id)", ["displayName": name, "joinCode": "ABCDEF"]) }
    }

    // MARK: Helpers

    private func ref(_ path: String) -> DocumentReference {
        let group = db.collection(FirestoreLayout.groups).document(groupID)
        let parts = path.split(separator: "/").map(String.init)
        return parts.count == 2 ? group.collection(parts[0]).document(parts[1]) : group
    }

    private func write(_ path: String, _ fields: [String: Any]) { ref(path).setData(fields, completion: { _ in }) }

    private func read(_ path: String) async -> [String: Any]? {
        (try? await ref(path).getDocument(source: .cache))?.data().map(FirebaseSync.plain)
    }

    private actor Lost { var photos: [String] = []; func add(_ p: String) { photos.append(p) }
        func drop(_ p: String?) { photos.removeAll { p == nil || $0 == p } } }

    /// `server`: the fields it has for any doc asked about (empty: it refused it; nil: can't tell).
    private func launch(server: [String: Bool]? = nil, lost: Lost? = nil, songs: Lost? = nil) -> FirebaseSync {
        launch(lost: lost, songs: songs) { server }
    }

    /// The same, answering each lookup with `lookup`.
    private func launch(lost: Lost? = nil, songs: Lost? = nil, lookup: @escaping @Sendable () async throws -> [String: Bool]?) -> FirebaseSync {
        let now = self.now, me = self.me
        return FirebaseSync(groupID: groupID, fallbackDisplayName: "Alex", db: db, store: store, calendar: calendar,
                            photoCache: cache,
                            archive: SharedPhotoArchive(jpeg: { _ in nil }, notShared: { photo, _ in await lost?.add(photo) },
                                                        songLeftOut: { photo, _, _ in await songs?.add(photo) },
                                                        forgetSongNotice: { photo, _ in await songs?.drop(photo) }),
                            identity: { me },
                            server: ServerLookup(waitForQueue: { _ in }, fields: { _ in try await lookup() }), now: { now })
    }

    /// Something to do in the middle of a lookup, and how many there were.
    private actor Lookups {
        private(set) var count = 0
        private var onLookup: (@Sendable () -> Void)?
        func set(_ f: @escaping @Sendable () -> Void) { onLookup = f }
        func add() { count += 1; onLookup?() }
    }

    private static let denied = NSError(domain: FirestoreErrorDomain, code: FirestoreErrorCode.permissionDenied.rawValue)

    private var flagged: SessionSummary {
        SessionSummary(id: "bio:20261218", memberID: me, classID: "bio", classLabel: "Bio", scheduledStart: now,
                       scheduledEnd: now.addingTimeInterval(3000), minutesPresent: 0, status: .unverified, notOnThisWeek: true)
    }

    private var pending: PendingWrites { store.pending(groupID: groupID, memberID: me) }

    private func snapshot(_ sync: FirebaseSync, where ok: @escaping @Sendable (GroupSnapshot) -> Bool) async throws -> GroupSnapshot {
        let found = await withTaskGroup(of: GroupSnapshot?.self) { group in
            group.addTask {
                for await s in await sync.observeGroup() where ok(s) { return s }
                return nil
            }
            group.addTask { try? await Task.sleep(nanoseconds: 10_000_000_000); return nil }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
        return try XCTUnwrap(found, "no such snapshot within 10 s")
    }

    // MARK: Locks

    /// "Post photo" once froze the app for good: posting saved to `UserDefaults` while holding the lock that
    /// drawing the new photo needs, and saving waits for SwiftUI. Here a listener stands in for SwiftUI: during
    /// every save, another thread must be able to do what drawing a screen does.
    func testAScreenCanBeDrawnWhileSomethingIsSaved() async throws {
        let sync = launch(), relaunched = launch(server: [:])
        final class Seen: @unchecked Sendable {
            private let lock = NSLock()
            private var saves = 0, stuck = 0
            func add(isStuck: Bool) { lock.withLock { saves += 1; stuck += isStuck ? 1 : 0 } }
            var counts: (saves: Int, stuck: Int) { lock.withLock { (saves, stuck) } }
        }
        let seen = Seen()
        // Without a queue it's called on the thread that saves, before the save returns, like SwiftUI's own.
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: store.defaults,
                                                              queue: nil) { _ in
            guard seen.counts.stuck == 0 else { return seen.add(isStuck: true) }   // it's clear by now
            let drawn = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                for s in [sync, relaunched] { s.useListenerSet(.full) }
                drawn.signal()
            }
            seen.add(isStuck: drawn.wait(timeout: .now() + 15) == .timedOut)
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        func check(_ what: String, _ action: () async throws -> Void) async rethrows {
            let before = seen.counts.saves
            try await action()
            XCTAssertGreaterThan(seen.counts.saves, before, "\(what) saves something")
            XCTAssertEqual(seen.counts.stuck, 0, what)
        }
        var posted = ""
        try await check("posting a photo") {
            posted = try await sync.publishPhoto(jpeg, selfie: selfie, metadata: PhotoMetadata(sessionID: "s", takenAt: now, caption: "hi"))
        }
        try await check("sending a class") { try await sync.publish([flagged]) }
        try await check("taking a class back") { try await sync.unpublish([flagged.id]) }
        try await check("deleting a photo") { try await sync.deletePhoto(posted) }
        await check("asking the server again") { _ = await relaunched.settlePending() }
        sync.markLeft()
        try await launch().publish([flagged])
        await check("leaving") { await sync.clearSaved(uid: me) }
        XCTAssertEqual(pending.entries, [])
    }

    /// The main thread never waits for a save: one that's under way can be waiting for the main thread.
    @MainActor
    func testTheServersAnswerDoesntWaitForASave() async throws {
        let sync = launch()
        let saving = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        let first = OnlyOnce()
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: store.defaults,
                                                              queue: nil) { _ in
            guard first.claim() else { return }
            saving.signal()
            _ = goOn.wait(timeout: .now() + 30)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let summaries = [flagged]
        let publishing = Task.detached { try await sync.publish(summaries) }
        let began = await Task.detached { saving.wait(timeout: .now() + 30) == .success }.value
        XCTAssertTrue(began)

        // While it's being saved: the answer to a photo, as Firestore gives it, on the main thread.
        let write = PendingWrite(photoID: "p", metadata: PhotoMetadata(sessionID: "s", takenAt: now), hasPost: true)
        let before = Date()
        sync.answer(to: write, uid: me)(nil)
        XCTAssertLessThan(Date().timeIntervalSince(before), 10, "the main thread waited for the save")
        goOn.signal()
        try await publishing.value
    }

    /// Leaving while something is being saved: nothing of it stays.
    func testLeavingDuringASaveLeavesNothing() async throws {
        let sync = launch()
        let saving = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        let first = OnlyOnce()
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: store.defaults,
                                                              queue: nil) { _ in
            guard first.claim() else { return }
            saving.signal()
            _ = goOn.wait(timeout: .now() + 30)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let summaries = [flagged], uid = me
        let publishing = Task.detached { try await sync.publish(summaries) }
        let began = await Task.detached { saving.wait(timeout: .now() + 30) == .success }.value
        XCTAssertTrue(began)
        sync.markLeft()
        let clearing = Task.detached { await sync.clearSaved(uid: uid) }
        try await Task.sleep(nanoseconds: 200_000_000)
        goOn.signal()
        try await publishing.value
        await clearing.value
        XCTAssertEqual(pending.entries, [])
        XCTAssertEqual(store.ledger(groupID: groupID, memberID: me), PublishLedger())
    }

    private final class OnlyOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var isTaken = false
        func claim() -> Bool { lock.withLock { defer { isTaken = true }; return !isTaken } }
    }

    // MARK: Photos

    func testAPhotoRefusedWhileTheAppWasClosedIsSentAgainWithoutTheSelfie() async throws {
        let first = launch()
        let id = try await first.publishPhoto(jpeg, selfie: selfie, metadata: PhotoMetadata(sessionID: "s", takenAt: now, caption: "hi"))
        XCTAssertEqual(pending.entries.map(\.id), [id], "saved until the server answers")
        let before = await read("photos/\(id)")
        XCTAssertNotNil(before?["selfie"])

        // Can't tell yet: nothing happens.
        let offline = await launch(server: nil).settlePending()
        XCTAssertFalse(offline)
        XCTAssertEqual(pending.entry(id)?.tries, 1)

        // Relaunched; the server refused it.
        let again = await launch(server: [:]).settlePending()
        XCTAssertFalse(again)
        let photo = await read("photos/\(id)"), post = await read("feed/\(id)")
        XCTAssertNil(photo?["selfie"])
        XCTAssertEqual(photo?["jpeg"] as? Data, jpeg)
        XCTAssertEqual(post?["caption"] as? String, "hi", "the same post, under the same id")
        XCTAssertEqual(pending.entry(id)?.tries, 2)

        // And now it has it.
        _ = await launch(server: ["stored": true]).settlePending()
        XCTAssertTrue(pending.isEmpty)
        withExtendedLifetime(first) {}
    }

    func testAPhotoTheServerNeverTakesStopsCountingAsShared() async throws {
        let lost = Lost()
        let id = try await launch().publishPhoto(jpeg, selfie: nil, metadata: PhotoMetadata(takenAt: now))
        for _ in 0..<3 { _ = await launch(server: [:], lost: lost).settlePending() }
        let photos = await lost.photos
        XCTAssertEqual(photos, [id])
        XCTAssertTrue(pending.isEmpty)
    }

    // MARK: Songs

    private var song: PostSong {
        PostSong(id: 7, title: "Front Row", artist: "The Early Birds", link: "https://music.apple.com/us/album/1",
                 preview: "https://audio-ssl.itunes.apple.com/a.m4a", start: 5, isExplicit: false)!
    }

    /// The new rules aren't pasted yet: the photo arrives with its selfie, without the song, and I hear of it.
    func testAPhotoWhoseSongIsRefusedGoesOutWithoutIt() async throws {
        let songs = Lost(), lost = Lost()
        let first = launch(lost: lost, songs: songs)
        let id = try await first.publishPhoto(jpeg, selfie: selfie,
                                              metadata: PhotoMetadata(sessionID: "s", takenAt: now, caption: "hi", song: song))
        let sent = await read("feed/\(id)")
        XCTAssertEqual(FirestoreLayout.post(id: id, fields: sent ?? [:])?.song, song)

        // It isn't there, but nobody heard a refusal: maybe it never left the phone.
        _ = await launch(server: [:], lost: lost, songs: songs).settlePending()
        let whole = await read("feed/\(id)"), wholePhoto = await read("photos/\(id)")
        XCTAssertEqual(FirestoreLayout.post(id: id, fields: whole ?? [:])?.song, song)
        XCTAssertEqual(wholePhoto?["selfie"] as? Data, selfie)

        _ = await launch(server: [:], lost: lost, songs: songs).settlePending()
        let post = await read("feed/\(id)"), photo = await read("photos/\(id)")
        XCTAssertNil(post?["song"])
        XCTAssertEqual(post?["caption"] as? String, "hi")
        XCTAssertEqual(photo?["selfie"] as? Data, selfie, "the selfie wasn't the problem")
        var told = await songs.photos
        XCTAssertEqual(told, [], "not before the server has it")

        _ = await launch(server: ["stored": true], lost: lost, songs: songs).settlePending()
        told = await songs.photos
        let gone = await lost.photos
        XCTAssertEqual(told, [id])
        XCTAssertEqual(gone, [], "it counts as shared")
        XCTAssertTrue(pending.isEmpty)
        withExtendedLifetime(first) {}
    }

    /// The same when the answer comes while the app is open.
    func testTheAnswerToAPostWithoutItsSongTellsMeOnce() async throws {
        let songs = Lost(), sync = launch(server: nil, songs: songs)
        let id = try await sync.publishPhoto(jpeg, selfie: nil, metadata: PhotoMetadata(takenAt: now, song: song))
        for _ in 0..<2 { _ = await launch(server: [:], songs: songs).settlePending() }
        let resent = try XCTUnwrap(pending.entry(id))
        for _ in 0..<2 { sync.answer(to: resent, uid: me)(nil) }
        for _ in 0..<100 {
            if await !songs.photos.isEmpty { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        let told = await songs.photos
        XCTAssertEqual(told, [id])
    }

    /// Refused while the app is open, by rules from before songs and selfies: first without the song, then without
    /// the selfie too, always the same post.
    func testASongAndThenItsSelfieAreRefused() async throws {
        let songs = Lost(), lost = Lost(), sync = launch(server: [:], lost: lost, songs: songs)
        let id = try await sync.publishPhoto(jpeg, selfie: selfie, metadata: PhotoMetadata(takenAt: now, caption: "hi", song: song))
        sync.answer(to: try XCTUnwrap(pending.entry(id)), uid: me)(Self.denied)
        try await until("without the song") { await read("feed/\(id)")?["song"] == nil }
        var photo = await read("photos/\(id)")
        XCTAssertEqual(photo?["selfie"] as? Data, selfie)

        sync.answer(to: try XCTUnwrap(pending.entry(id)), uid: me)(Self.denied)
        try await until("without the selfie") { await read("photos/\(id)")?["selfie"] == nil }
        photo = await read("photos/\(id)")
        XCTAssertEqual(photo?["jpeg"] as? Data, jpeg)
        let post = await read("feed/\(id)")
        XCTAssertEqual(post?["caption"] as? String, "hi")
        XCTAssertEqual(pending.entries.map(\.id), [id])
        var told = await songs.photos
        XCTAssertEqual(told, [])

        sync.answer(to: try XCTUnwrap(pending.entry(id)), uid: me)(nil)
        try await until("told") { await !songs.photos.isEmpty }
        told = await songs.photos
        let gone = await lost.photos
        XCTAssertEqual(told, [id])
        XCTAssertEqual(gone, [])
        XCTAssertTrue(pending.isEmpty)
    }

    /// "Posted to Lab Rats, without the song" is not said about a photo or a Crew that's gone.
    func testDeletingThePhotoOrLeavingTakesItsNoticeAway() async throws {
        for leaves in [false, true] {
            let songs = Lost(), sync = launch(server: [:], songs: songs)
            let id = try await sync.publishPhoto(jpeg, selfie: nil, metadata: PhotoMetadata(takenAt: now, song: song))
            let resent = try XCTUnwrap(pending.entry(id)).retried
            sync.answer(to: resent, uid: me)(nil)
            try await until("told") { await !songs.photos.isEmpty }
            if leaves {
                sync.markLeft()
                await sync.clearSaved(uid: me)
            } else {
                try await sync.deletePhoto(id)
            }
            let told = await songs.photos
            XCTAssertEqual(told, [])
        }
    }

    private func until(_ what: String, _ isTrue: () async -> Bool) async throws {
        for _ in 0..<100 {
            if await isTrue() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("not within 5 s: \(what)")
    }

    func testASongTheServerTookIsNotReportedAndNotAllowedToLookKeepsIt() async throws {
        let songs = Lost(), denied = Self.denied
        let id = try await launch().publishPhoto(jpeg, selfie: nil, metadata: PhotoMetadata(takenAt: now, song: song))
        _ = await launch(songs: songs) { throw denied }.settlePending()
        let post = await read("feed/\(id)")
        XCTAssertNotNil(post?["song"], "not in the Crew any more, say: nothing is sent again")
        _ = await launch(server: ["stored": true], songs: songs).settlePending()
        let told = await songs.photos
        XCTAssertEqual(told, [])
        XCTAssertTrue(pending.isEmpty)
    }

    // MARK: Deleting a photo

    /// Offline, before the photo itself was sent, and with the app closed in between: it never comes back.
    func testADeletedPhotoIsNotPostedByWhatWasStillWaiting() async throws {
        let lost = Lost(), sync = launch(lost: lost)
        let id = try await sync.publishPhoto(jpeg, selfie: selfie, metadata: PhotoMetadata(sessionID: "s", takenAt: now, caption: "hi"))
        try await sync.deletePhoto(id)
        XCTAssertEqual(pending.entries.map(\.id), [PendingWrite.deletionID(id)], "the post isn't waiting any more")
        var photos = await lost.photos
        XCTAssertEqual(photos, [id], "my archive knows it isn't posted there")
        XCTAssertNil(cache.data(for: id))
        XCTAssertNil(cache.data(for: FirestoreLayout.selfieCacheKey(id)))

        // The answer to the post comes now, and it's no: nothing is sent again.
        let refused = PendingWrite(photoID: id, metadata: PhotoMetadata(sessionID: "s", takenAt: now, caption: "hi"), hasPost: true)
        sync.answer(to: refused, uid: me)(Self.denied)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pending.entries.map(\.id), [PendingWrite.deletionID(id)])

        _ = await launch(server: nil, lost: lost).settlePending()
        XCTAssertFalse(pending.isEmpty, "offline: it goes on waiting")
        _ = await launch(server: [:], lost: lost).settlePending()
        XCTAssertTrue(pending.isEmpty)
        photos = await lost.photos
        XCTAssertEqual(photos, [id, id], "told again, in case the app was closed before it heard")
        for path in ["photos/\(id)", "feed/\(id)"] {
            let fields = await read(path)
            XCTAssertNil(fields, path)
        }
    }

    func testADeleteTheServerDidntTakeIsSentAgain() async throws {
        write("photos/uidA_old", ["memberId": me, "jpeg": jpeg, "takenAt": now])
        write("feed/uidA_old", ["authorId": me, "type": "photo", "photoId": "uidA_old", "createdAt": now])
        try await launch().deletePhoto("uidA_old")
        // As if it had never been queued.
        write("photos/uidA_old", ["memberId": me, "jpeg": jpeg, "takenAt": now])
        write("feed/uidA_old", ["authorId": me, "type": "photo", "photoId": "uidA_old", "createdAt": now])
        _ = await launch(server: ["still": true]).settlePending()
        for path in ["photos/uidA_old", "feed/uidA_old"] {
            let fields = await read(path)
            XCTAssertNil(fields, path)
        }
        XCTAssertEqual(pending.entry(PendingWrite.deletionID("uidA_old"))?.tries, 2, "remembered until it's gone")
    }

    func testOnlyMyOwnPhotoCanBeDeleted() async throws {
        write("feed/uidB_1", ["authorId": "uidB", "type": "photo", "photoId": "uidB_1", "createdAt": now])
        do {
            try await launch().deletePhoto("uidB_1")
            XCTFail("should throw")
        } catch { XCTAssertEqual(error as? SocialError, .notYourPhoto) }
        XCTAssertTrue(pending.isEmpty)
        let post = await read("feed/uidB_1")
        XCTAssertNotNil(post)
    }

    /// A friend deleted theirs: the copy this phone downloaded goes too, not only the post.
    func testAFriendsDeletedPhotoLeavesThisPhone() async throws {
        write("feed/uidB_1", ["authorId": "uidB", "type": "photo", "photoId": "uidB_1", "createdAt": now])
        for id in ["uidB_1", "uidB_2", FirestoreLayout.selfieCacheKey("uidB_1")] { cache.store(jpeg, for: id) }
        let sync = launch()
        sync.useListenerSet(.light)
        _ = try await snapshot(sync) { !$0.posts.isEmpty }
        ref("feed/uidB_1").delete(completion: { _ in })
        _ = try await snapshot(sync) { $0.posts.isEmpty }
        for _ in 0..<100 where cache.data(for: "uidB_1") != nil { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertNil(cache.data(for: "uidB_1"))
        XCTAssertNil(cache.data(for: FirestoreLayout.selfieCacheKey("uidB_1")))
        XCTAssertNotNil(cache.data(for: "uidB_2"))
    }

    // MARK: Not allowed to look

    func testAWriteIMayNotLookUpCostsAFewReadsAndNoMore() async throws {
        let lost = Lost(), lookups = Lookups(), denied = Self.denied
        let id = try await launch().publishPhoto(jpeg, selfie: selfie, metadata: PhotoMetadata(takenAt: now))
        for n in 1...PendingWrite.maxDenials + 3 {
            _ = await launch(lost: lost) { await lookups.add(); throw denied }.settlePending()
            XCTAssertEqual(pending.entry(id)?.denials, n < PendingWrite.maxDenials ? n : nil)
        }
        let count = await lookups.count, photos = await lost.photos
        XCTAssertEqual(count, PendingWrite.maxDenials)
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(photos, [], "not known to be missing: it still counts as shared")
    }

    func testOfflineNeverUsesUpTheLooks() async throws {
        let id = try await launch().publishPhoto(jpeg, selfie: nil, metadata: PhotoMetadata(takenAt: now))
        let offline = NSError(domain: FirestoreErrorDomain, code: FirestoreErrorCode.unavailable.rawValue)
        XCTAssertFalse(ServerLookup.isDenied(offline))
        XCTAssertTrue(ServerLookup.isDenied(Self.denied))
        for _ in 0..<PendingWrite.maxDenials + 1 { _ = await launch { throw offline }.settlePending() }
        let entry = try XCTUnwrap(pending.entry(id))
        XCTAssertNil(entry.denials)
    }

    @MainActor
    func testReloadsCheckOnlyOncePerRunAndForegroundAlways() async throws {
        let wasFake = DataFlags.useFakeData
        DataFlags.useFakeData = false
        defer { DataFlags.useFakeData = wasFake }
        try await launch().publish([flagged])
        store.membership = CircleMembership(groupID: groupID, groupName: "Flat 4", inviteCode: "ABCDEF")
        let lookups = Lookups(), me = self.me
        let sync = launch { await lookups.add(); return nil }
        var uid: String?
        let provider = SyncProvider(isFirebaseConfigured: true, store: store, currentUID: { uid }, makeSync: { _, _, _ in sync })
        func count(after wait: UInt64 = 300_000_000) async -> Int {
            try? await Task.sleep(nanoseconds: wait)
            return await lookups.count
        }

        provider.settlePendingWritesAtLaunch()
        var n = await count()
        XCTAssertEqual(n, 0, "not signed in yet")
        uid = me
        for _ in 0..<3 {
            provider.settlePendingWritesAtLaunch()
            n = await count()
            XCTAssertEqual(n, 1, "later reloads don't ask again")
        }
        provider.settlePendingWrites()
        n = await count()
        XCTAssertEqual(n, 2, "foreground")
    }

    // MARK: Leaving a Crew

    func testLeavingWhileSettlingBringsNothingBack() async throws {
        let store = self.store!, groupID = self.groupID, me = self.me
        // With `markLeft`, and with only the saved entries cleared (an instance the provider let go of).
        for marks in [true, false] {
            let lost = Lost(), lookups = Lookups()
            let id = try await launch().publishPhoto(jpeg, selfie: selfie, metadata: PhotoMetadata(takenAt: now))
            let sync = launch(lost: lost) { await lookups.add(); return [:] }   // refused: it would be sent again
            await lookups.set { [weak sync] in
                if marks { sync?.markLeft() }
                store.savePending(PendingWrites(), groupID: groupID, memberID: me)
            }
            _ = await sync.settlePending()
            let count = await lookups.count, photos = await lost.photos, photo = await read("photos/\(id)")
            XCTAssertEqual(count, 1)
            XCTAssertTrue(pending.isEmpty, "nothing to post after rejoining")
            XCTAssertNotNil(photo?["selfie"], "not written again")
            XCTAssertEqual(photos, [])
        }
    }

    func testTheOldInstanceLeavesARejoinedCrewAlone() async throws {
        let old = launch()
        try await old.publish([flagged])
        old.markLeft()
        store.savePending(PendingWrites(), groupID: groupID, memberID: me)
        store.clearLedger(groupID: groupID, memberID: me)

        try await old.publish([flagged])
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(store.ledger(groupID: groupID, memberID: me).changed([flagged], weekStart: .distantPast), [flagged], "nothing recorded as sent")

        try await launch().publish([flagged])   // rejoined
        try await old.unpublish([flagged.id])
        XCTAssertEqual(pending.entries.map(\.id), [PendingWrite.notOnID(flagged.id)])
        XCTAssertEqual(store.ledger(groupID: groupID, memberID: me).changed([flagged], weekStart: .distantPast), [])
    }

    // MARK: My own selfie

    @MainActor
    func testISeeTheSelfieMyCrewGot() async throws {
        let selfie = self.selfie
        let id = try await launch().publishPhoto(jpeg, selfie: selfie, metadata: PhotoMetadata(takenAt: now))
        let before = await SocialModel.sharedSelfie(id, service: launch(), archived: { selfie })
        XCTAssertEqual(before, selfie)
        _ = await launch(server: [:]).settlePending()   // refused, sent again without it
        let after = await SocialModel.sharedSelfie(id, service: launch(), archived: { selfie })
        XCTAssertNil(after, "the Crew has none, though my archive does")
        let unknown = await SocialModel.sharedSelfie("uidA_unknown", service: launch(), archived: { selfie })
        XCTAssertEqual(unknown, selfie, "can't be told offline: my copy")
    }

    // MARK: Signatures and the bet

    func testARefusedDrawingLeavesADateOnlySignature() async throws {
        write("proposals/uidB_p", ["proposerId": "uidB", "createdAt": now, "type": "agreement", "text": "Loser buys pizza",
                                   "acceptances": ["uidB": now], "outcome": "agreed", "closedAt": now,
                                   "effectiveFrom": now.addingTimeInterval(4 * 86_400)])
        try await launch().signAgreement(strokes: strokes)
        let drawn = await read("signatures/\(me)")
        XCTAssertNotNil(drawn?["strokes"])
        _ = await launch(server: [:]).settlePending()
        let plain = await read("signatures/\(me)")
        XCTAssertNil(plain?["strokes"])
        XCTAssertEqual(plain?["signedAt"] as? Date, now, "signed when I signed")
        // Signing again with a drawing says so instead of dropping it.
        do {
            try await launch().signAgreement(strokes: strokes)
            XCTFail("should throw")
        } catch { XCTAssertEqual(error as? SocialError, .alreadySigned) }
    }

    func testASignatureUnderAnotherTextIsNeverWritten() async throws {
        // I was writing a first bet; uidB's came in, agreed and signed.
        write("proposals/uidB_p", ["proposerId": "uidB", "createdAt": now, "type": "agreement", "text": "Loser buys pizza",
                                   "acceptances": ["uidB": now], "outcome": "agreed", "closedAt": now,
                                   "effectiveFrom": now.addingTimeInterval(4 * 86_400)])
        write("signatures/uidB", ["signedAt": now, "effectiveFrom": now.addingTimeInterval(4 * 86_400)])
        let sync = launch()
        _ = try await snapshot(sync) { !$0.signatures.isEmpty && !$0.proposals.isEmpty }
        for drawn in [strokes, nil] {
            do {
                _ = try await sync.proposeAgreement("Loser sings", strokes: drawn, seen: "Loser sings")
                XCTFail("should throw")
            } catch { XCTAssertEqual(error as? SocialError, .notTheFirstBet) }
            do {
                try await sync.signAgreement(strokes: drawn, seen: "Loser sings")
                XCTFail("should throw")
            } catch { XCTAssertEqual(error as? SocialError, .betChanged) }
        }
        let refused = await read("signatures/\(me)")
        XCTAssertNil(refused)
        XCTAssertTrue(pending.isEmpty, "nor kept to send later")
        try await sync.signAgreement(strokes: strokes, seen: "Loser buys pizza")
        let signed = await read("signatures/\(me)")
        XCTAssertNotNil(signed?["strokes"])
    }

    func testTheAuthorsDrawingAndTheFallbackForTheWholeBet() async throws {
        let proposal = try await launch().proposeAgreement("Loser buys pizza", strokes: strokes)
        let drawn = await read("signatures/\(me)")
        XCTAssertEqual((drawn?["strokes"] as? Data)?.count, strokes.encodedSize)
        XCTAssertEqual(pending.entries.count, 1)
        _ = await launch(server: [:]).settlePending()
        let plain = await read("signatures/\(me)"), bet = await read("proposals/\(proposal.id)")
        XCTAssertNotNil(plain?["signedAt"])
        XCTAssertNil(plain?["strokes"])
        XCTAssertEqual(bet?["text"] as? String, "Loser buys pizza")
        XCTAssertEqual(bet?["outcome"] as? String, "agreed")
    }

    // MARK: "Not on this week"

    func testARefusedFlagIsPublishedAgain() async throws {
        let flagged = self.flagged
        try await launch().publish([flagged])
        XCTAssertEqual(pending.entries.map(\.id), [PendingWrite.notOnID(flagged.id)])
        XCTAssertEqual(store.ledger(groupID: groupID, memberID: me).changed([flagged], weekStart: .distantPast), [], "counts as sent")

        let again = await launch(server: ["isCancelled": true]).settlePending()
        XCTAssertTrue(again, "a doc without the flag doesn't count: reload")
        XCTAssertEqual(store.ledger(groupID: groupID, memberID: me).changed([flagged], weekStart: .distantPast), [flagged], "goes out with the next publish")
        XCTAssertTrue(pending.isEmpty)

        try await launch().publish([flagged])
        let kept = await launch(server: ["notOn": true]).settlePending()
        XCTAssertFalse(kept)
        XCTAssertTrue(pending.isEmpty)

        // Undone while it was waiting: nothing left to check.
        var other = flagged
        other.id = "bio:20261221"
        try await launch().publish([other])
        try await launch().unpublish([other.id])
        XCTAssertTrue(pending.isEmpty)
    }

    // MARK: Photo ids from older builds

    func testAnUpdateSendsOnlyThisWeeksPhotoIDsAgain() async throws {
        func bio(_ day: String, daysAgo: Double, photo: String?) -> SessionSummary {
            let start = now.addingTimeInterval(-daysAgo * 86_400)
            return SessionSummary(id: "bio:\(day)", memberID: me, classID: "bio", classLabel: "Bio 101", scheduledStart: start,
                                  scheduledEnd: start.addingTimeInterval(3000), minutesPresent: 0, status: .unverified, photoID: photo)
        }
        // Tuesday, and Tuesday last week, as an older build sent them: with the archive's ids.
        let mine = [bio("20261208", daysAgo: 9, photo: "local-1"), bio("20261215", daysAgo: 2, photo: "local-2")]
        try await launch().publish(mine)

        let photos = [CrewPhoto(archiveID: "local-1", sessionID: "bio:20261208", takenAt: mine[0].scheduledStart, sharedID: "uidA_1"),
                      CrewPhoto(archiveID: "local-2", sessionID: "bio:20261215", takenAt: mine[1].scheduledStart, sharedID: "uidA_2")]
        var updated = CrewFanout.summaries(mine, photos: photos)
        try await launch().publish(updated)
        var lastWeek = await read("summaries/uidA_bio:20261208"), thisWeek = await read("summaries/uidA_bio:20261215")
        XCTAssertEqual(lastWeek?["photoId"] as? String, "local-1", "not written again")
        XCTAssertEqual(thisWeek?["photoId"] as? String, "uidA_2", "the id of the photo in this Crew")

        // Something else about the older class still goes out, with the right id.
        updated[0].resolutionNote = "Phone died"
        try await launch().publish(updated)
        lastWeek = await read("summaries/uidA_bio:20261208")
        XCTAssertEqual(lastWeek?["resolutionNote"] as? String, "Phone died")
        XCTAssertEqual(lastWeek?["photoId"] as? String, "uidA_1")

        // The server refuses this week's photo: the Crew is told there is one, not where.
        try await launch().publish(CrewFanout.summaries(mine, photos: [photos[0]]))
        thisWeek = await read("summaries/uidA_bio:20261215")
        XCTAssertNil(thisWeek?["photoId"])
        XCTAssertEqual(thisWeek?["hasClassPhoto"] as? Bool, true)
    }

    // MARK: A badge on last week's photo

    func testABadgeNeedsNoSnapshotOfThePhoto() async throws {
        write("feed/uidA_old", ["authorId": me, "type": "photo", "photoId": "uidA_old", "createdAt": now.addingTimeInterval(-9 * 86_400)])
        let sync = launch()
        sync.useListenerSet(.light)
        _ = try await snapshot(sync) { $0.posts.isEmpty }
        try await sync.setPostBadge(.perfectWeek, at: BadgePosition(x: 0.25, y: 0.75), on: "photo:uidA_old")
        var post = await read("feed/uidA_old")
        XCTAssertEqual(post.flatMap { FirestoreLayout.post(id: "uidA_old", fields: $0) }?.badge, .perfectWeek)
        XCTAssertEqual(post.flatMap { FirestoreLayout.post(id: "uidA_old", fields: $0) }?.badgePosition, BadgePosition(x: 0.25, y: 0.75))
        try await sync.setPostBadge(.perfectWeek, on: "photo:uidA_old")
        post = await read("feed/uidA_old")
        XCTAssertNil(post?["badgeAt"], "back to the default corner")
        try await sync.setPostBadge(nil, on: "photo:uidA_old")
        post = await read("feed/uidA_old")
        XCTAssertNil(post?["badge"])
        do {
            try await sync.setPostBadge(.perfectWeek, on: "photo:uidB_1")
            XCTFail("should throw")
        } catch { XCTAssertEqual(error as? SocialError, .itemNotInFeed("photo:uidB_1")) }
    }

    // MARK: A Crew that isn't on screen

    func testActingInALightCrew() async throws {
        let taken = now.addingTimeInterval(-3600)
        write("feed/uidB_1", ["authorId": "uidB", "type": "photo", "photoId": "uidB_1", "createdAt": taken])
        write("comments/uidB_x", ["itemId": "photo:uidB_1", "authorId": "uidB", "text": "hello", "createdAt": taken, "reports": [String: Any]()])
        write("cancellations/uidB_c", ["posterId": "uidB", "sessionId": "bio:20261217", "classId": "bio", "classLabel": "Bio",
                                       "scheduledStart": taken, "scheduledEnd": now, "postedAt": taken,
                                       "challenge": ["challengerId": "uidC", "challengedAt": taken] as [String: Any],
                                       "votes": ["uidC": ["keep": false, "at": taken] as [String: Any]] as [String: Any]])
        let sync = launch()
        sync.useListenerSet(.light)
        let light = try await snapshot(sync) { !$0.posts.isEmpty && !$0.cancellations.isEmpty }
        XCTAssertEqual(light.loaded, [])
        XCTAssertTrue(light.comments.isEmpty)

        try await sync.voteOnCancellation("uidB_c", keep: true)
        let voted = await read("cancellations/uidB_c")
        XCTAssertNotNil((voted?["votes"] as? [String: Any])?[me])

        // Without anyone holding them, the command loads the reactions itself.
        try await sync.react("🔥", to: "photo:uidB_1")
        let reaction = await read("reactions/\(FirestoreLayout.reactionDocID(memberID: me, itemID: "photo:uidB_1", emoji: "🔥"))")
        XCTAssertNotNil(reaction)

        sync.holdConversations()
        let open = try await snapshot(sync) { $0.loaded.contains(.conversations) && !$0.reactions.isEmpty }
        XCTAssertEqual(open.comments.map(\.text), ["hello"])
        sync.releaseConversations()
        let closed = try await snapshot(sync) { !$0.loaded.contains(.conversations) }
        XCTAssertTrue(closed.reactions.isEmpty)

        // The bet isn't loaded here: proposing must not look like the Crew's first one.
        do {
            _ = try await sync.proposeAgreement("Mine", strokes: nil)
            XCTFail("should throw")
        } catch { XCTAssertEqual(error as? SocialError, .notLoaded) }
    }
}
