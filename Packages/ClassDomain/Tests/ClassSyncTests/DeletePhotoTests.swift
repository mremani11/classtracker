import XCTest
import ClassDomain
@testable import ClassSync

/// Deleting my photo from a Crew: the post goes, the class still counts, and nothing posts it again.
final class DeletePhotoTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    /// Thursday 17 Dec 2026, 16:00 New York.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }
    private var classStart: Date { now.addingTimeInterval(-6 * 3600) }

    private func crew(_ id: String) -> FakeSync {
        let now = self.now
        let members = [Member(id: "me", displayName: "Me"), Member(id: "sam", displayName: "Sam")]
        return FakeSync(currentMember: members[0],
                        group: FriendGroup(id: id, name: id, memberIDs: members.map(\.id), agreement: ""),
                        members: members, calendar: calendar, now: { now })
    }

    private func summary(photo: String?) -> SessionSummary {
        SessionSummary(id: "bio:20261217", memberID: "me", classID: "bio", classLabel: "Bio 101", scheduledStart: classStart,
                       scheduledEnd: classStart.addingTimeInterval(3000), minutesPresent: 0, status: .unverified, photoID: photo)
    }

    private var metadata: PhotoMetadata {
        PhotoMetadata(sessionID: "bio:20261217", classID: "bio", takenAt: classStart.addingTimeInterval(600), caption: "hi")
    }

    func testThePostGoesAndTheClassStillCounts() async throws {
        let now = self.now, calendar = self.calendar
        let sync = crew("a")
        let id = try await sync.publishPhoto(Data([1]), selfie: Data([2]), metadata: metadata)
        let itemID = FeedItem.photoID(id)
        try await sync.publish([summary(photo: id)])
        try await sync.setPinnedPhotos([PinnedPhoto(photoID: id, classLabel: "Bio 101", takenAt: classStart, pinnedAt: now)])
        try await sync.simulateRemote {
            _ = try $0.react("🔥", to: itemID, by: "sam", at: now, calendar: calendar)
            _ = try $0.comment(id: "c", text: "nice", on: itemID, by: "sam", at: now, calendar: calendar)
        }
        let before = await sync.snapshot()
        XCTAssertEqual(before.feed(at: now, calendar: calendar).count, 1)

        try await sync.deletePhoto(id)
        let after = await sync.snapshot()
        XCTAssertTrue(after.posts.isEmpty)
        XCTAssertTrue(after.feed(at: now, calendar: calendar).isEmpty, "its comments and reactions show nowhere")
        XCTAssertEqual(after.member("me")?.pinnedPhotos, [])
        let data = try await sync.photoData(id), selfie = try await sync.selfieData(id)
        XCTAssertNil(data)
        XCTAssertNil(selfie)

        let mine = try XCTUnwrap(after.summaries.first)
        XCTAssertNil(mine.photoID, "no link to a photo that's gone")
        XCTAssertTrue(mine.hasClassPhoto)
        XCTAssertTrue(mine.hasVerifiedSeal)
        XCTAssertEqual(mine.scoringState(at: now), .counted(attended: true))
        XCTAssertEqual(Scoring.weeklyLeaderboard(memberIDs: ["me", "sam"], sessions: after.summaries, weekContaining: now, calendar: calendar, at: now),
                       Scoring.weeklyLeaderboard(memberIDs: ["me", "sam"], sessions: before.summaries, weekContaining: now, calendar: calendar, at: now))

        try await sync.deletePhoto(id)   // already gone
        // Commenting on it from a phone that hadn't heard.
        do {
            _ = try await sync.comment("late", on: itemID)
            XCTFail("should throw")
        } catch { XCTAssertEqual(error as? SocialError, .itemNotInFeed(itemID)) }
    }

    /// What my phone publishes after it: from my archive, which still has the photo.
    func testWhatIsPublishedAfterwards() {
        let mine = [summary(photo: "local-1")]
        func photo(_ id: String, minute: Double) -> CrewPhoto {
            CrewPhoto(archiveID: "local-\(id)", sessionID: "bio:20261217", takenAt: classStart.addingTimeInterval(minute * 60), sharedID: "me_\(id)")
        }
        let posted = CrewFanout.summaries(mine, photos: [photo("1", minute: 5), photo("2", minute: 9)])[0]
        XCTAssertEqual(posted.photoID, "me_1")
        XCTAssertEqual(CrewFanout.summaries(mine, photos: [photo("2", minute: 9)])[0].photoID, "me_2", "another one of that class is still there")
        let gone = CrewFanout.summaries(mine, photos: [])[0]
        XCTAssertNil(gone.photoID)
        XCTAssertTrue(gone.classPhotoTaken)
        XCTAssertEqual(gone.scoringState(at: now), .counted(attended: true))
        XCTAssertFalse(CrewFanout.canStay(posted, insteadOf: gone, weekStart: .distantFuture), "also corrected for an older class")
    }

    func testOnlyMyOwnAndOnlyInThatCrew() async throws {
        let a = crew("a"), b = crew("b")
        let inA = try await a.publishPhoto(Data([1]), metadata: metadata), inB = try await b.publishPhoto(Data([1]), metadata: metadata)
        try await a.deletePhoto(inA)
        let left = await b.snapshot()
        XCTAssertEqual(left.posts.map(\.id), [FeedItem.photoID(inB)])

        var other = left
        XCTAssertThrowsError(try other.deletePhoto(inB, by: "sam")) { XCTAssertEqual($0 as? SocialError, .notYourPhoto) }
        XCTAssertEqual(other, left)
    }

    // MARK: Waiting for the server

    private var post: PendingWrite { PendingWrite(photoID: "me_1", metadata: metadata, hasPost: true) }

    func testADeletionEndsAPostThatIsStillWaiting() throws {
        var all = PendingWrites()
        all.put(post)
        all.put(PendingWrite(photoID: "me_2", metadata: metadata, hasPost: true))
        let deletion = PendingWrite(deletingPhotoID: "me_1")
        all.put(deletion)
        XCTAssertEqual(all.entries.map(\.id), ["me_2", deletion.id])
        all.put(post.retried)
        XCTAssertNil(all.entry("me_1"), "it never comes back")
        XCTAssertEqual(try JSONDecoder().decode(PendingWrites.self, from: JSONEncoder().encode(all)), all, "survives a relaunch")
    }

    func testADeletionIsNeverGivenUp() throws {
        var write = PendingWrite(deletingPhotoID: "me_1")
        XCTAssertEqual(write.next(after: .stored), .done)
        XCTAssertEqual(write.next(after: .unknown), .wait)
        for round in 1...3 {
            var sent = 0
            while case .resend(let again) = write.next(after: .missing) {
                write = again
                sent += 1
                if sent > PendingWrite.maxTries { return XCTFail("over and over in one go") }
            }
            guard case .askAgain(let later) = write.next(after: .missing) else { return XCTFail("round \(round)") }
            XCTAssertEqual(later.id, write.id)
            XCTAssertEqual(later.payload, write.payload)
            write = later
        }
    }
}
