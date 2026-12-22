import XCTest
import ClassDomain
import ClassSync

/// Stage 3, several Crews: attendance goes to every Crew I'm in, a photo only to the ones I pick,
/// and a Crew without the photo still sees that I went (no photo link at all).
final class SeveralCrewsTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    /// Thursday 17 Dec 2026, 16:00 New York.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }

    private let me = Member(id: "me", displayName: "Me")

    private func crew(_ id: String, friend: String) -> FakeSync {
        let now = self.now
        let members = [me, Member(id: friend, displayName: friend.capitalized)]
        return FakeSync(currentMember: me,
                        group: FriendGroup(id: id, name: id.uppercased(), memberIDs: members.map(\.id), agreement: ""),
                        members: members, calendar: calendar, now: { now })
    }

    /// Bio this morning: the tracker saw nothing (location off), but I took an in-class photo
    /// (local archive id "local-1").
    private func photoClass() -> SessionSummary {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9))!
        return SessionSummary(id: "bio:20261217", memberID: "me", classID: "bio", classLabel: "Bio 101",
                              scheduledStart: start, scheduledEnd: start.addingTimeInterval(50 * 60),
                              minutesPresent: 0, status: .unverified, photoID: "local-1")
    }

    private func plainClass() -> SessionSummary {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 11))!
        return SessionSummary(id: "calc:20261217", memberID: "me", classID: "calc", classLabel: "Calc",
                              scheduledStart: start, scheduledEnd: start.addingTimeInterval(50 * 60),
                              minutesPresent: 48, status: .verified)
    }

    // MARK: - Fan-out

    func testSummaryAsACrewSeesIt() {
        let s = photoClass()
        let shared = CrewFanout.summary(s, photoVisible: true)
        XCTAssertEqual(shared.photoID, "local-1")
        XCTAssertFalse(shared.classPhotoTaken, "the photo id already says it")

        let elsewhere = CrewFanout.summary(s, photoVisible: false)
        XCTAssertNil(elsewhere.photoID, "no photo link at all")
        XCTAssertTrue(elsewhere.classPhotoTaken)
        XCTAssertTrue(elsewhere.hasVerifiedSeal)
        XCTAssertEqual(elsewhere.scoringState(at: now), shared.scoringState(at: now))

        // A class without a photo is the same in every Crew.
        XCTAssertEqual(CrewFanout.summary(plainClass(), photoVisible: false), plainClass())
        XCTAssertEqual(CrewFanout.summary(plainClass(), photoVisible: true), plainClass())

        // The fact alone (photo shared nowhere I can name) stays a fact.
        var factOnly = s
        factOnly.photoID = nil
        factOnly.classPhotoTaken = true
        XCTAssertEqual(CrewFanout.summary(factOnly, photoVisible: true), factOnly)
    }

    func testSummariesForEachCrewFollowWherePhotosWent() {
        let mine = [photoClass(), plainClass()]
        let photoCrews = ["local-1": Set(["crew-a"])]
        let a = CrewFanout.summaries(mine, forCrew: "crew-a", photoCrews: photoCrews)
        let b = CrewFanout.summaries(mine, forCrew: "crew-b", photoCrews: photoCrews)
        XCTAssertEqual(a.map(\.photoID), ["local-1", nil])
        XCTAssertEqual(b.map(\.photoID), [nil, nil])
        XCTAssertEqual(b.map(\.classPhotoTaken), [true, false])
        // A photo id the map doesn't cover counts as not posted to this Crew: the fact only, never a
        // link to a photo the Crew may not have. (The app always covers every id: its
        // `CrewPhotoSharing` maps ids missing from the archive to the Crew of the time.)
        let unknown = CrewFanout.summaries(mine, forCrew: "crew-b", photoCrews: [:])
        XCTAssertEqual(unknown.first?.photoID, nil)
        XCTAssertEqual(unknown.first?.classPhotoTaken, true)
    }

    func testTwoCrewsAttendanceEverywhereAPhotoOnlyWherePicked() async throws {
        let crewA = crew("crew-a", friend: "ria")
        let crewB = crew("crew-b", friend: "sam")
        let crews: [String: FakeSync] = ["crew-a": crewA, "crew-b": crewB]

        // The photo is posted to crew A only.
        let photoID = try await crewA.publishPhoto(Data([1, 2, 3]),
                                                   metadata: PhotoMetadata(sessionID: "bio:20261217", classID: "bio",
                                                                           takenAt: photoClass().scheduledStart.addingTimeInterval(600)))
        let photoCrews = ["local-1": Set(["crew-a"])]

        // Attendance goes to every Crew.
        for (id, sync) in crews {
            try await sync.publish(CrewFanout.summaries([photoClass(), plainClass()], forCrew: id, photoCrews: photoCrews))
        }

        let a = await crewA.snapshot()
        let b = await crewB.snapshot()
        XCTAssertEqual(a.summaries.count, 2)
        XCTAssertEqual(b.summaries.count, 2, "attendance appears in both")

        // Crew A: the photo, its post, the seal.
        let bioA = try XCTUnwrap(a.summaries.first { $0.id == "bio:20261217" })
        XCTAssertEqual(bioA.photoID, "local-1")
        XCTAssertEqual(a.posts.map(\.id), [FeedItem.photoID(photoID)])
        XCTAssertTrue(a.hasVerifiedSeal(try XCTUnwrap(a.posts.first)))
        let photoInA = try await crewA.photoData(photoID)
        XCTAssertEqual(photoInA, Data([1, 2, 3]))

        // Crew B: only "went". No photo id, no post, no bytes.
        let bioB = try XCTUnwrap(b.summaries.first { $0.id == "bio:20261217" })
        XCTAssertNil(bioB.photoID)
        XCTAssertTrue(bioB.hasClassPhoto)
        XCTAssertTrue(bioB.hasVerifiedSeal)
        XCTAssertEqual(bioB.scoringState(at: now), .counted(attended: true))
        XCTAssertTrue(b.posts.isEmpty)
        XCTAssertTrue(b.feed(at: now, calendar: calendar).isEmpty)
        let photoInB = try await crewB.photoData(photoID)
        XCTAssertNil(photoInB)

        // Same score in both Crews.
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        XCTAssertEqual(Scoring.score(for: "me", sessions: a.summaries, in: week, at: now),
                       Scoring.score(for: "me", sessions: b.summaries, in: week, at: now))
    }

    func testLeavingOneCrewLeavesTheOtherIntact() async throws {
        let crewA = crew("crew-a", friend: "ria")
        let crewB = crew("crew-b", friend: "sam")
        for (id, sync) in [("crew-a", crewA), ("crew-b", crewB)] {
            try await sync.publish(CrewFanout.summaries([plainClass()], forCrew: id, photoCrews: [:]))
        }
        var list = CrewList()
        try list.add(CrewMembership(groupID: "crew-a", groupName: "A", inviteCode: "AAAAAA"))
        try list.add(CrewMembership(groupID: "crew-b", groupName: "B", inviteCode: "BBBBBB"))
        list.select("crew-a")
        let beforeB = await crewB.snapshot()

        await crewA.leave()
        list.remove("crew-a")

        let afterA = await crewA.snapshot()
        XCTAssertFalse(afterA.group.memberIDs.contains("me"), "quietly gone from A")
        XCTAssertFalse(afterA.summaries.contains { $0.memberID == "me" }, "A shows current members only")
        XCTAssertTrue(afterA.posts.isEmpty, "no system post")
        let afterB = await crewB.snapshot()
        XCTAssertEqual(afterB, beforeB, "B untouched")
        XCTAssertEqual(list.crews.map(\.groupID), ["crew-b"])
        XCTAssertEqual(list.selectedID, "crew-b", "the remaining Crew is shown")
    }

    // MARK: - My Crews

    func testCrewListAddSelectRemoveAndLimit() throws {
        var list = CrewList()
        XCTAssertNil(list.selected)
        XCTAssertEqual(CrewList.maxCrews, 10)
        for i in 0..<CrewList.maxCrews {
            try list.add(CrewMembership(groupID: "g\(i)", groupName: "Crew \(i)", inviteCode: "CODE\(i)"))
        }
        XCTAssertEqual(list.selectedID, "g9", "a new Crew is shown at once")
        XCTAssertTrue(list.isFull)
        XCTAssertThrowsError(try list.add(CrewMembership(groupID: "g10", groupName: "One too many", inviteCode: "X"))) {
            XCTAssertEqual($0 as? CrewError, .limitReached(10))
        }
        // Joining a Crew I'm already in updates it, even when full.
        try list.add(CrewMembership(groupID: "g3", groupName: "Renamed", inviteCode: "CODE3"))
        XCTAssertEqual(list.crews.count, 10)
        XCTAssertEqual(list.crews[3].groupName, "Renamed")
        XCTAssertEqual(list.selectedID, "g3")

        list.select("nope")
        XCTAssertEqual(list.selectedID, "g3", "unknown ids are ignored")
        list.remove("g3")
        XCTAssertEqual(list.selectedID, "g0")
        XCTAssertFalse(list.isFull)
        for i in [0, 1, 2, 4, 5, 6, 7, 8, 9] { list.remove("g\(i)") }
        XCTAssertTrue(list.crews.isEmpty)
        XCTAssertNil(list.selectedID)
    }

    func testTheOneCircleIsKeptWhenUpdating() throws {
        let legacy = CrewMembership(groupID: "g1", groupName: "Flat 4", inviteCode: "ABCDEF")
        let migrated = CrewList.migrating(legacy: legacy)
        XCTAssertEqual(migrated.crews, [legacy])
        XCTAssertEqual(migrated.selectedID, "g1")
        XCTAssertEqual(CrewList.migrating(legacy: nil), CrewList())

        // Old stored JSON (the app's CircleMembership) decodes as a Crew.
        let old = Data(#"{"groupID":"g1","groupName":"Flat 4","inviteCode":"ABCDEF"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(CrewMembership.self, from: old), legacy)
        let list = try JSONDecoder().decode(CrewList.self, from: JSONEncoder().encode(migrated))
        XCTAssertEqual(list, migrated)
    }

    func testPhotoCrewChoiceDefaultsToAllAndRemembers() {
        let ids = ["a", "b", "c"]
        var choice = PhotoCrewChoice(crewIDs: ids, remembered: nil)
        XCTAssertTrue(choice.isAll)
        XCTAssertEqual(choice.chosen, ids)
        XCTAssertNil(choice.remembered, "all Crews (new ones included)")

        choice.toggle("b")
        XCTAssertFalse(choice.isAll)
        XCTAssertEqual(choice.chosen, ["a", "c"])
        XCTAssertEqual(choice.remembered, ["a", "c"])
        choice.toggle("a")
        choice.toggle("c")
        XCTAssertTrue(choice.chosen.isEmpty)
        XCTAssertFalse(choice.canPost)
        choice.setAll(true)
        XCTAssertEqual(choice.chosen, ids)
        choice.setAll(false)
        XCTAssertTrue(choice.chosen.isEmpty)

        // The last choice comes back, minus Crews I left; nothing left means all.
        let back = PhotoCrewChoice(crewIDs: ["a", "c", "d"], remembered: ["c", "b"])
        XCTAssertEqual(back.chosen, ["c"])
        XCTAssertEqual(PhotoCrewChoice(crewIDs: ["a"], remembered: ["gone"]).chosen, ["a"])
        XCTAssertEqual(PhotoCrewChoice(crewIDs: [], remembered: nil).chosen, [])
    }

    // MARK: - Profile pictures

    func testProfilePictureReachesTheCrewAndCanBeRemoved() async throws {
        let crewA = crew("crew-a", friend: "ria")
        try await crewA.setProfilePicture(Data([9, 9]))
        let set = await crewA.snapshot().member("me")?.profilePicture
        XCTAssertEqual(set, Data([9, 9]))
        try await crewA.setProfilePicture(nil)
        let removed = await crewA.snapshot().member("me")?.profilePicture
        XCTAssertNil(removed)

        var snap = await crewA.snapshot()
        XCTAssertThrowsError(try snap.setProfilePicture(Data([1]), for: "stranger"))
    }

    func testOldMemberDocsDecodeWithoutAPicture() throws {
        let old = Data(#"{"id":"u","displayName":"Sam","pinnedPhotos":[]}"#.utf8)
        let m = try JSONDecoder().decode(Member.self, from: old)
        XCTAssertNil(m.profilePicture)
    }

    // MARK: - Fake data

    func testFakeDataHasTwoCrews() throws {
        let crews = SeedData.crews(now: now, calendar: calendar)
        XCTAssertGreaterThanOrEqual(crews.count, 2)
        XCTAssertEqual(Set(crews.map(\.group.id)).count, crews.count)
        let me = crews[0].members[0].id
        for crew in crews {
            XCTAssertTrue(crew.group.memberIDs.contains(me), "I'm in every fake Crew")
        }
        let first = crews[0], second = crews[1]
        XCTAssertEqual(first, SeedData.generate(now: now, calendar: calendar), "the first is today's seed")

        // My attendance is in both; my photos only in the first, the second sees "went".
        let mineFirst = first.summaries.filter { $0.memberID == me }
        let mineSecond = second.summaries.filter { $0.memberID == me }
        XCTAssertEqual(mineFirst.map(\.key), mineSecond.map(\.key))
        XCTAssertTrue(mineSecond.allSatisfy { $0.photoID == nil })
        XCTAssertTrue(mineSecond.contains { $0.classPhotoTaken })
        for (a, b) in zip(mineFirst, mineSecond) {
            XCTAssertEqual(a.scoringState(at: now), b.scoringState(at: now))
            XCTAssertEqual(a.hasVerifiedSeal, b.hasVerifiedSeal)
        }
        XCTAssertFalse(second.posts.contains { $0.memberID == me })
        XCTAssertTrue(second.members.first { $0.id == me }?.pinnedPhotos.isEmpty ?? false,
                      "no pins pointing at photos this Crew never got")

        // Everything in the second Crew belongs to its members and obeys the rules.
        let ids = Set(second.group.memberIDs)
        XCTAssertTrue(second.summaries.allSatisfy { ids.contains($0.memberID) })
        XCTAssertTrue(second.posts.allSatisfy { ids.contains($0.memberID) })
        let itemIDs = Set(second.snapshot.feedItems(at: now, calendar: calendar).map(\.id))
            .union(second.posts.map(\.id))
        XCTAssertTrue(second.reactions.allSatisfy { ids.contains($0.memberID) && itemIDs.contains($0.itemID) })
        XCTAssertTrue(second.comments.allSatisfy { ids.contains($0.authorID) && itemIDs.contains($0.itemID) })
        let commentIDs = Set(second.comments.map(\.id))
        XCTAssertTrue(second.comments.allSatisfy { $0.replyToID.map(commentIDs.contains) ?? true })
        XCTAssertTrue(second.cancellations.allSatisfy { ids.contains($0.posterID) })
    }
}
