import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Profile pins and shared photos on Firestore, and the live wiring: one `FirebaseSync` (one set of
/// listeners) per circle, shared by Home and the social screens.
final class LiveSyncWiringTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_768_400_000)
    private func at(_ offset: TimeInterval) -> Date { now.addingTimeInterval(offset) }
    private func pin(_ id: String, _ pinnedOffset: TimeInterval, label: String = "Bio 101") -> PinnedPhoto {
        PinnedPhoto(photoID: id, classLabel: label, takenAt: at(pinnedOffset - 600), pinnedAt: at(pinnedOffset))
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ct-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func temporaryStore(membership: CircleMembership?) -> CircleStore {
        let suite = "ct-tests-\(UUID().uuidString)"
        let store = CircleStore(defaults: UserDefaults(suiteName: suite)!)
        store.membership = membership
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return store
    }

    // MARK: - Pins mapping

    func testPinsRoundTripThroughTheMemberDoc() {
        let pins = [pin("uidA_old", -86_400), pin("uidA_new", 0, label: "Calc II")]
        let update = FirestoreLayout.pinnedPhotosUpdate(pins)
        XCTAssertEqual(Set(update.keys), ["pinnedPhotos"], "touches only the pins")
        var fields = FirestoreLayout.memberFields(displayName: "Sam", joinCode: "ABCDEF")
        fields.merge(update) { _, new in new }
        let member = FirestoreLayout.member(id: "uidA", fields: fields)
        XCTAssertEqual(member.pinnedPhotos, ProfilePins.normalised(pins))
        XCTAssertEqual(member.pinnedPhotos.first?.photoID, "uidA_new", "newest pin first")
        XCTAssertEqual(member.displayName, "Sam")
    }

    func testMemberWithoutPinsOrWithBadEntries() {
        XCTAssertEqual(FirestoreLayout.member(id: "u", fields: ["displayName": "Sam"]).pinnedPhotos, [])
        let good = FirestoreLayout.pinFields(pin("uidA_p", 0))
        let fields: [String: Any] = ["displayName": "Sam", "pinnedPhotos": [
            good,
            ["photoId": "a/b", "takenAt": now, "pinnedAt": now] as [String: Any],   // not a doc id
            ["photoId": "uidA_q", "takenAt": "yesterday"] as [String: Any],          // wrong types
            "not a map",
        ] as [Any]]
        XCTAssertEqual(FirestoreLayout.member(id: "u", fields: fields).pinnedPhotos.map(\.photoID), ["uidA_p"])
        XCTAssertEqual(FirestoreLayout.member(id: "u", fields: ["displayName": "Sam", "pinnedPhotos": 3]).pinnedPhotos, [])
    }

    func testPinsUpdateKeepsOnePerPhotoAndCapsTheList() {
        let duplicate = [pin("uidA_p", 0), pin("uidA_p", 60)]
        let one = FirestoreLayout.pinnedPhotosUpdate(duplicate)["pinnedPhotos"] as? [[String: Any]]
        XCTAssertEqual(one?.count, 1)
        XCTAssertEqual(one?.first?["pinnedAt"] as? Date, at(60), "the latest pin wins")

        let many = (0..<(FirestoreLayout.maxPinnedPhotos + 5)).map { pin("uidA_\($0)", TimeInterval($0) * 60) }
        let capped = FirestoreLayout.pinnedPhotosUpdate(many)["pinnedPhotos"] as? [[String: Any]]
        XCTAssertEqual(capped?.count, FirestoreLayout.maxPinnedPhotos)
        XCTAssertEqual(capped?.first?["photoId"] as? String, "uidA_\(FirestoreLayout.maxPinnedPhotos + 4)",
                       "the oldest pins drop off")
        let none = FirestoreLayout.pinnedPhotosUpdate([])["pinnedPhotos"] as? [[String: Any]]
        XCTAssertEqual(none?.count, 0, "unpinning everything writes an empty list")
    }

    func testPhotoBytesAndDocIDs() {
        let jpeg = Data([0xFF, 0xD8, 0xFF])
        XCTAssertEqual(FirestoreLayout.photoJPEG(fields: ["jpeg": jpeg]), jpeg)
        XCTAssertNil(FirestoreLayout.photoJPEG(fields: ["jpeg": Data()]))
        XCTAssertNil(FirestoreLayout.photoJPEG(fields: [:]))
        XCTAssertTrue(FirestoreLayout.isValidDocID(FirestoreLayout.newPhotoDocID(memberID: "uidA")))
        for bad in ["", "a/b", ".", "..", "__x__"] { XCTAssertFalse(FirestoreLayout.isValidDocID(bad), bad) }
    }

    // MARK: - Photo cache

    func testPhotoCacheKeepsPhotosOnDisk() throws {
        let dir = try temporaryDirectory()
        let jpeg = Data((0..<60_000).map { UInt8($0 % 251) })
        SharedPhotoCache(directory: dir).store(jpeg, for: "uidA_p1")
        let relaunched = SharedPhotoCache(directory: dir)
        XCTAssertEqual(relaunched.data(for: "uidA_p1"), jpeg, "survives a new instance (relaunch)")
        XCTAssertNil(relaunched.data(for: "uidA_other"))
        relaunched.removeAll()
        XCTAssertNil(SharedPhotoCache(directory: dir).data(for: "uidA_p1"))
    }

    func testPhotoCacheRefusesPathLikeIDs() throws {
        let cache = SharedPhotoCache(directory: try temporaryDirectory())
        for bad in ["", "../escape", "a/b", "a\\b", "c:d", ".."] {
            cache.store(Data([1]), for: bad)
            XCTAssertNil(cache.data(for: bad), bad)
            XCTAssertNil(cache.fileURL(bad), bad)
        }
    }

    // MARK: - Real Firebase SDK, offline

    func testPinsRoundTripThroughOfflineFirestore() async throws {
        let pins = [pin("uidA_p1", -3600), pin("uidA_p2", 0, label: "Calc II")]
        let member = try await FirestoreSelfTest.memberPinsRoundTrip(memberID: "uidA", pins: pins)
        XCTAssertEqual(member?.pinnedPhotos, ProfilePins.normalised(pins))
        XCTAssertEqual(member?.displayName, "Sam")
    }

    func testPhotoDataReadsThePhotoDocAndCachesIt() async throws {
        let jpeg = Data((0..<60_000).map { UInt8($0 % 241) })
        let start = Date(timeIntervalSince1970: 1_768_298_400)
        let s = SessionSummary(id: "bio:20260113", memberID: "uidA", classID: "bio", classLabel: "Bio 101",
                               scheduledStart: start, scheduledEnd: start.addingTimeInterval(3000), minutesPresent: 45,
                               status: .verified, isTest: false, isCancelled: false, photoID: nil, resolutionNote: nil)
        // Writes groups/selftest-group/photos/selftest-photo into the offline cache.
        _ = try await FirestoreSelfTest.roundTrip(s, photo: jpeg,
                                                  metadata: PhotoMetadata(sessionID: s.id, classID: s.classID, takenAt: start))
        let dir = try temporaryDirectory()
        let db = try await FirestoreSelfTest.offlineFirestore()
        let sync = FirebaseSync(groupID: "selftest-group", fallbackDisplayName: "Sam", db: db,
                                store: temporaryStore(membership: nil), photoCache: SharedPhotoCache(directory: dir))

        let fetched = try await sync.photoData("selftest-photo")
        XCTAssertEqual(fetched, jpeg)
        XCTAssertEqual(SharedPhotoCache(directory: dir).data(for: "selftest-photo"), jpeg, "kept on disk")
        let badID = try await sync.photoData("a/b")
        XCTAssertNil(badID, "an id with a slash is refused, not passed to Firestore")
    }

    // MARK: - Wiring: one listener set per circle

    func testHomeAndFeedShareOneListenerSet() async throws {
        let db = try await FirestoreSelfTest.offlineFirestore()
        let sync = FirebaseSync(groupID: "selftest-wiring", fallbackDisplayName: "Sam", db: db,
                                store: temporaryStore(membership: nil),
                                photoCache: SharedPhotoCache(directory: try temporaryDirectory()))
        XCTAssertFalse(sync.isListening)
        let home = await sync.observeGroup()
        let feed = await sync.observeGroup()
        XCTAssertTrue(sync.isListening)
        XCTAssertEqual(sync.observerCount, 2, "two observers on one pipeline")
        _ = (home, feed)
    }

    @MainActor
    func testProviderHandsOutOneSyncPerCircle() async throws {
        let db = try await FirestoreSelfTest.offlineFirestore()
        let membership = CircleMembership(groupID: "g1", groupName: "Bio crew", inviteCode: "ABCDEF")
        var made = 0
        let make: (String, String, CircleStore) -> FirebaseSync = { groupID, name, store in
            made += 1
            return FirebaseSync(groupID: groupID, fallbackDisplayName: name, db: db, store: store)
        }

        let provider = SyncProvider(isFirebaseConfigured: true, store: temporaryStore(membership: membership),
                                    makeSync: make)
        let first = try XCTUnwrap(provider.firebaseSync)
        XCTAssertTrue(provider.firebaseSync === first, "Home and the Feed get the same instance")
        XCTAssertEqual(first.groupID, "g1")
        XCTAssertEqual(made, 1)
        XCTAssertEqual(provider.status, .inCircle(membership))

        let notJoined = SyncProvider(isFirebaseConfigured: true, store: temporaryStore(membership: nil), makeSync: make)
        XCTAssertNil(notJoined.firebaseSync)
        let notSetUp = SyncProvider(isFirebaseConfigured: false, store: temporaryStore(membership: membership),
                                    makeSync: make)
        XCTAssertNil(notSetUp.firebaseSync)
        XCTAssertEqual(made, 1)
    }
}
