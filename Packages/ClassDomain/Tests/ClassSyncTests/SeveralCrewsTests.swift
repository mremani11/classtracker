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

    func testAClassThatIsOffIsSentTwoWeeksAhead() {
        func off(_ days: Double) -> SessionSummary {
            var s = plainClass()
            s.id = "calc:\(days)"
            s.scheduledStart = now.addingTimeInterval(days * 86_400)
            s.scheduledEnd = s.scheduledStart.addingTimeInterval(50 * 60)
            s.notOnThisWeek = true
            return s
        }
        let mine = [plainClass()] + [-20, 1, 13.9, 14.1, 40].map(off)
        XCTAssertEqual(CrewFanout.due(mine, at: now).map(\.id), mine.prefix(4).map(\.id), "what has been always stays")
        XCTAssertEqual(CrewFanout.due(mine, at: now.addingTimeInterval(86_400)).count, 5, "a day later, one more")
    }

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

    private func photo(_ archiveID: String, session: String = "bio:20261217", minute: Double = 10, sharedID: String) -> CrewPhoto {
        CrewPhoto(archiveID: archiveID, sessionID: session, takenAt: photoClass().scheduledStart.addingTimeInterval(minute * 60),
                  sharedID: sharedID)
    }

    func testEachCrewGetsItsOwnPhotoID() {
        let mine = [photoClass(), plainClass()]
        let a = CrewFanout.summaries(mine, photos: [photo("local-1", sharedID: "me_A")])
        let b = CrewFanout.summaries(mine, photos: [])
        XCTAssertEqual(a.map(\.photoID), ["me_A", nil], "the photo as this Crew has it, never the archive's id")
        XCTAssertEqual(a.map(\.classPhotoTaken), [false, false])
        XCTAssertEqual(b.map(\.photoID), [nil, nil])
        XCTAssertEqual(b.map(\.classPhotoTaken), [true, false])
        XCTAssertEqual(a.map { $0.scoringState(at: now) }, mine.map { $0.scoringState(at: now) })
        XCTAssertEqual(b.map { $0.scoringState(at: now) }, mine.map { $0.scoringState(at: now) })
        XCTAssertEqual(mine[0].photoID, "local-1", "mine keep the archive's id")
    }

    /// Photo 1 went to Crew A, photo 2 to Crew B: each shows the one it has.
    func testSeveralPhotosOfOneClass() {
        let mine = [photoClass()]   // its photo is local-1
        XCTAssertEqual(CrewFanout.summaries(mine, photos: [photo("local-1", sharedID: "me_A1")])[0].photoID, "me_A1")
        XCTAssertEqual(CrewFanout.summaries(mine, photos: [photo("local-2", minute: 20, sharedID: "me_B2")])[0].photoID, "me_B2")

        let later = photo("local-2", minute: 20, sharedID: "me_C2"), latest = photo("local-3", minute: 30, sharedID: "me_C3")
        XCTAssertEqual(CrewFanout.summaries(mine, photos: [latest, later])[0].photoID, "me_C2", "the earliest it has")
        let first = photo("local-0", minute: 1, sharedID: "me_D0")
        XCTAssertEqual(CrewFanout.summaries(mine, photos: [first, photo("local-1", sharedID: "me_D1")])[0].photoID, "me_D1",
                       "the class's own photo goes before an earlier one")

        let other = photo("local-9", session: "calc:20261217", sharedID: "me_9")
        XCTAssertNil(CrewFanout.summaries(mine, photos: [other])[0].photoID, "another class's")
        // A photo doesn't make a class count that doesn't count on this phone.
        XCTAssertEqual(CrewFanout.summaries([plainClass()], photos: [other]), [plainClass()])
    }

    func testACrewNeverGetsTestClasses() {
        var test = plainClass()
        test.id = "home:20261217"
        test.isTest = true
        let mine = [plainClass(), test]
        XCTAssertEqual(CrewFanout.withoutTests(mine, known: [:]), [plainClass()])
        XCTAssertEqual(CrewFanout.withoutTests(mine, known: [test.key: test]), [plainClass()])
        var counted = test
        counted.isTest = false
        XCTAssertEqual(CrewFanout.withoutTests(mine, known: [test.key: counted]), mine, "once more, so that it stops counting")
    }

    func testACrewsCodeCanChange() {
        var list = CrewList(crews: [CrewMembership(groupID: "a", groupName: "A", inviteCode: "ABCDEF"),
                                    CrewMembership(groupID: "b", groupName: "B", inviteCode: "K7M4QX")])
        list.setCode("b", to: "R4T9WZ")
        list.setCode("gone", to: "GHJKMN")
        XCTAssertEqual(list.crews.map(\.inviteCode), ["ABCDEF", "R4T9WZ"])
        XCTAssertEqual(list.crews.map(\.groupName), ["A", "B"])
    }

    // MARK: - What an update doesn't send again

    func testAnOlderBuildsSummariesFromBeforeThisWeekStay() {
        let monday = Scoring.weekInterval(containing: now, calendar: calendar).start
        func stays(_ written: SessionSummary, _ new: SessionSummary, week: Date) -> Bool {
            CrewFanout.canStay(written, insteadOf: new, weekStart: week)
        }
        let old = photoClass()   // with the archive's id, as older builds sent it
        let new = CrewFanout.summaries([old], photos: [photo("local-1", sharedID: "me_A")])[0]
        let nextMonday = monday.addingTimeInterval(7 * 86_400)
        XCTAssertFalse(stays(old, new, week: monday), "this week's is sent, so friends see the photo")
        XCTAssertTrue(stays(old, new, week: nextMonday))
        let fact = CrewFanout.summary(old, photoVisible: false)
        XCTAssertTrue(stays(old, fact, week: nextMonday), "not in this Crew")
        XCTAssertTrue(stays(fact, new, week: nextMonday), "an older build only said there is one")

        // Everything else is still sent, however old the class is.
        var noted = new
        noted.resolutionNote = "Phone died"
        XCTAssertFalse(stays(old, noted, week: nextMonday))
        XCTAssertFalse(stays(new, fact, week: nextMonday), "the Crew's server refused the photo")
        var without = old
        without.photoID = nil
        XCTAssertFalse(stays(without, new, week: nextMonday), "it didn't count before")
        XCTAssertFalse(stays(old, without, week: nextMonday))
    }

    /// My phone lost the result, and I said I was there.
    func testANoteDoesNotReplaceWhatLocationCounted() {
        var noted = plainClass()
        noted.status = .unverified
        noted.minutesPresent = 0
        noted.photoID = nil
        noted.resolutionNote = "I was there"
        var counted = noted
        counted.status = .verified
        counted.minutesPresent = 50
        counted.resolutionNote = nil
        func stays(_ written: SessionSummary, _ new: SessionSummary) -> Bool { CrewFanout.canStay(written, insteadOf: new, weekStart: .distantPast) }
        XCTAssertTrue(stays(counted, noted))
        // The same with the photo it was counted with; a photo the Crew doesn't know of is news.
        var photographed = noted, both = counted
        photographed.photoID = "me_1"
        XCTAssertFalse(stays(counted, photographed))
        both.photoID = "me_1"
        XCTAssertTrue(stays(both, photographed))
        photographed.photoID = "me_2"
        XCTAssertFalse(stays(both, photographed))
        var unsure = noted, missed = noted, cancelled = noted
        unsure.resolutionNote = nil
        XCTAssertFalse(stays(unsure, noted), "the answer goes to the Crew")
        missed.status = .missed
        XCTAssertFalse(stays(missed, noted))
        cancelled.isCancelled = true
        XCTAssertFalse(stays(counted, cancelled))
    }

    func testTwoCrewsAttendanceEverywhereAPhotoOnlyWherePicked() async throws {
        let crewA = crew("crew-a", friend: "ria")
        let crewB = crew("crew-b", friend: "sam")
        let crews: [String: FakeSync] = ["crew-a": crewA, "crew-b": crewB]

        // The photo is posted to crew A only.
        let photoID = try await crewA.publishPhoto(Data([1, 2, 3]),
                                                   metadata: PhotoMetadata(sessionID: "bio:20261217", classID: "bio",
                                                                           takenAt: photoClass().scheduledStart.addingTimeInterval(600)))
        let photos = ["crew-a": [photo("local-1", sharedID: photoID)]]

        // Attendance goes to every Crew.
        for (id, sync) in crews {
            try await sync.publish(CrewFanout.summaries([photoClass(), plainClass()], photos: photos[id] ?? []))
        }

        let a = await crewA.snapshot()
        let b = await crewB.snapshot()
        XCTAssertEqual(a.summaries.count, 2)
        XCTAssertEqual(b.summaries.count, 2, "attendance appears in both")

        // Crew A: the photo, its post, the seal.
        let bioA = try XCTUnwrap(a.summaries.first { $0.id == "bio:20261217" })
        XCTAssertEqual(bioA.photoID, photoID, "the photo of its post, so a friend's page finds it")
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
        for sync in [crewA, crewB] {
            try await sync.publish(CrewFanout.summaries([plainClass()], photos: []))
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

    /// The made-up timetable and its history cover the same weeks: no class is over without a result, and the
    /// month before them has none ("16 of 17 in November" over two weeks of question marks).
    func testEveryFakeClassThatIsOverHasAResult() throws {
        for day in stride(from: 0, to: 40, by: 3) {
            let now = self.now.addingTimeInterval(Double(day) * 86_400 + 13 * 3600)
            let seed = SeedData.generate(now: now, calendar: calendar)
            let known = Set(seed.summaries.filter { $0.memberID == SeedData.meID && !$0.isTest }.map(\.id))
            let year = DateInterval(start: now.addingTimeInterval(-365 * 86_400), end: now)
            let over = SeedData.scheduledClasses(memberID: SeedData.meID, in: year, now: now, calendar: calendar)
                .filter { $0.scheduledEnd <= now }
            XCTAssertFalse(over.isEmpty)
            XCTAssertEqual(over.filter { !known.contains($0.id) }.map(\.id), [], "over, without a result")

            let first = try XCTUnwrap(seed.summaries.map(\.scheduledStart).min())
            let month = Scoring.monthInterval(containing: first, calendar: calendar)
            let planned = SeedData.scheduledClasses(memberID: SeedData.meID, in: month, now: now, calendar: calendar)
            let squares = ClassCalendar.classes(sessions: seed.summaries.filter { $0.memberID == SeedData.meID }, planned: planned,
                                                in: month, at: now)
            XCTAssertFalse(squares.contains { $0.mark == .unsure && !known.contains($0.id) })
            XCTAssertTrue(squares.allSatisfy { $0.start >= calendar.startOfDay(for: first) })
        }
    }
}
