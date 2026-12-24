import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// A photo that isn't in every Crew can still be posted from Me, and never twice to one Crew.
@MainActor
final class PostLaterTests: XCTestCase {
    private var directory = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("later-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private let taken = Date(timeIntervalSince1970: 1_768_298_500.25)

    private func add(to store: PhotoStore, takenAt: Date? = nil) throws -> PhotoRecord {
        let start = (takenAt ?? taken).addingTimeInterval(-60)
        let meeting = ClassMeeting(id: "bio#r0#d3", className: "Bio 101", placeID: "sci", weekday: 3, startMinute: 600,
                                   endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        return try store.add(ProcessedPhoto(archive: Data([1]), share: Data([2])),
                             occurrence: ClassOccurrence(meeting: meeting, start: start, end: start.addingTimeInterval(3000)), takenAt: takenAt ?? taken)
    }

    private func having(_ store: PhotoStore, _ id: String, posts: [String: [FeedItem]] = [:]) throws -> Set<String> {
        PostLater.crewsHaving(try XCTUnwrap(store.record(id: id)), legacyGroupID: "old", me: "me", posts: posts)
    }

    func testPostedDeletedAndPostedAgain() throws {
        let store = PhotoStore(directory: directory)
        let id = try add(to: store).id
        XCTAssertEqual(try having(store, id), [], "closed without posting")
        store.markShared(id, photoID: "me_1", groupID: "lab")
        XCTAssertEqual(try having(store, id), ["lab"])
        XCTAssertEqual(try having(PhotoStore(directory: directory), id), ["lab"], "also after a restart")

        store.markNotShared(photoID: "me_1", groupID: "lab")   // "Delete from Crews", or refused by the server
        XCTAssertEqual(try having(store, id), [], "it can be posted again")
        store.markShared(id, photoID: "me_2", groupID: "lab")
        store.markNotShared(photoID: "me_1", groupID: "lab")
        XCTAssertEqual(try having(store, id), ["lab"], "a late answer about the first post says nothing about this one")
    }

    /// The list on this phone couldn't be written after posting, but the Crew's feed shows the photo.
    func testTheFeedStopsASecondPost() throws {
        let store = PhotoStore(directory: directory)
        let id = try add(to: store).id
        func post(_ photoID: String, by member: String, at date: Date) -> FeedItem {
            FeedItem(id: FeedItem.photoID(photoID), memberID: member, createdAt: date, kind: .photo(photoID: photoID, sessionID: nil, caption: nil))
        }
        let posts = ["lab": [post("me_1", by: "me", at: taken)], "room": [post("jo_1", by: "jo", at: taken)]]
        XCTAssertEqual(try having(store, id, posts: posts), ["lab"])
    }

    /// The app was closed right after the post was saved for sending, before my archive heard of it.
    func testAPostStillOnItsWayStopsASecondOne() throws {
        let suite = "later-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let wasFake = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey)
        DataFlags.useFakeData = false
        defer { UserDefaults.standard.set(wasFake, forKey: DataFlags.useFakeDataKey) }

        let store = CircleStore(defaults: defaults)
        store.crews = CrewList(crews: ["lab", "room"].map { CrewMembership(groupID: $0, groupName: $0, inviteCode: "K7M4QX") })
        func waiting(_ date: Date) -> Set<String> {
            SyncProvider(isFirebaseConfigured: true, store: store, currentUID: { "me" }).crewsAwaitingPhoto(takenAt: date)
        }
        XCTAssertEqual(waiting(taken), [])
        var pending = PendingWrites()
        pending.put(PendingWrite(photoID: "me_1", metadata: PhotoMetadata(takenAt: taken), hasPost: true))
        store.savePending(pending, groupID: "lab", memberID: "me")
        XCTAssertEqual(waiting(taken), ["lab"])
        XCTAssertEqual(waiting(taken.addingTimeInterval(60)), [], "another photo")
        // Deleted before it was sent: it never goes there, so it can be posted again.
        pending.put(PendingWrite(deletingPhotoID: "me_1"))
        store.savePending(pending, groupID: "lab", memberID: "me")
        XCTAssertEqual(waiting(taken), [])
    }

    func testAPhotoFromBeforeSeveralCrews() {
        let old = PhotoRecord(id: "p", occurrenceID: "o", classID: "bio", className: "Bio", takenAt: taken, archiveBytes: 1, shareBytes: 1,
                              sharedPhotoID: "me_1")
        XCTAssertEqual(PostLater.crewsHaving(old, legacyGroupID: "old", me: nil, posts: [:]), ["old"])
    }

    /// With the made-up Crews: posted to one, offered for the other, and for none once both have it.
    func testOfferedOnlyWhereItIsMissing() async throws {
        let wasFake = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey), social = SocialModel.shared
        DataFlags.useFakeData = true
        social.refresh()
        defer {
            social.restartFakeCrews()
            UserDefaults.standard.set(wasFake, forKey: DataFlags.useFakeDataKey)
            social.refresh()
        }
        let now = Date()
        let record = try add(to: PhotoStore(directory: directory), takenAt: now)
        let crews = social.crewChoices.map(\.groupID)
        XCTAssertGreaterThan(crews.count, 1)
        XCTAssertEqual(PostLater.crewsWithout(record, now: now).map(\.groupID), crews)
        XCTAssertNil(PostLater.problem(record, to: crews, now: now))
        PostLater.sending = [record.id]
        XCTAssertNotNil(PostLater.problem(record, to: crews, now: now), "still on its way from a screen that was closed")
        PostLater.sending = []

        let me = try XCTUnwrap(CrewScreens.myID)
        var left = record
        left.sharedCrewPhotoIDs = ["a Crew I left": "me_1"]
        XCTAssertEqual(PostLater.crewsHaving(left), [])
        for (n, crew) in crews.enumerated() {
            let post = FeedItem(id: FeedItem.photoID("later-\(n)"), memberID: me, createdAt: now,
                                kind: .photo(photoID: "later-\(n)", sessionID: nil, caption: nil))
            await social.changeFakeCrew(crew) { _ = try? $0.addPost(post) }
            XCTAssertEqual(PostLater.crewsWithout(record, now: now).map(\.groupID), Array(crews.dropFirst(n + 1)))
        }

        // Next week there is nothing to offer, also with the screen still open.
        let nextWeek = now.addingTimeInterval(8 * 86_400)
        XCTAssertEqual(PostLater.crewsWithout(record, now: nextWeek).count, 0)
        XCTAssertEqual(PostLater.problem(record, to: crews, now: nextWeek), PhotoPosting.tooLate)
    }
}
