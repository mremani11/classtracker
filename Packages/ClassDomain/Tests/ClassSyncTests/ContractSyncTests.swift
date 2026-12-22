import XCTest
import ClassDomain
@testable import ClassSync

/// The shared contract for stages 4, 5, 7 and 8 through `FakeSync` (the same reducer `FirebaseSync`
/// runs): selfies, the badge on a photo, worn badges, signature strokes, retracting a summary, and
/// the fake data the new screens are built on.
final class ContractSyncTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    /// Thursday 17 Dec 2026, 16:00 New York.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }

    private func sync(as member: String = "alex") -> FakeSync {
        let now = self.now
        return FakeSync(seed: SeedData.generate(now: now, calendar: calendar), currentMemberID: member,
                        calendar: calendar, now: { now })
    }

    // MARK: Selfie (stage 5)

    func testPhotoWithSelfieRoundTrips() async throws {
        let sync = sync()
        let main = Data(repeating: 1, count: 60_000), selfie = Data(repeating: 2, count: 20_000)
        let id = try await sync.publishPhoto(main, selfie: selfie, metadata: PhotoMetadata(takenAt: now))
        let gotMain = try await sync.photoData(id)
        let gotSelfie = try await sync.selfieData(id)
        XCTAssertEqual(gotMain, main)
        XCTAssertEqual(gotSelfie, selfie)
        // Without one (and through the old call).
        let plain = try await sync.publishPhoto(main, metadata: PhotoMetadata(takenAt: now))
        let none = try await sync.selfieData(plain)
        XCTAssertNil(none)
    }

    func testPhotoBudget() async throws {
        XCTAssertEqual(PhotoBudget.maxMainBytes, 150_000)
        XCTAssertEqual(PhotoBudget.maxSelfieBytes, 40_000)
        XCTAssertLessThan(PhotoBudget.targetSelfieBytes, PhotoBudget.maxSelfieBytes)
        XCTAssertNoThrow(try PhotoBudget.check(main: Data(count: 150_000), selfie: Data(count: 40_000)))
        XCTAssertThrowsError(try PhotoBudget.check(main: Data(count: 150_001), selfie: nil)) {
            XCTAssertEqual($0 as? SocialError, .photoTooLarge(bytes: 150_001, limit: 150_000))
        }
        XCTAssertThrowsError(try PhotoBudget.check(main: Data(count: 10), selfie: Data(count: 40_001))) {
            XCTAssertEqual($0 as? SocialError, .selfieTooLarge(bytes: 40_001, limit: 40_000))
        }
        XCTAssertThrowsError(try PhotoBudget.check(main: Data(count: 10), selfie: Data())) { _ in }
        // FakeSync refuses an oversized selfie before storing anything.
        let sync = sync()
        do {
            _ = try await sync.publishPhoto(Data(count: 10), selfie: Data(count: 40_001), metadata: PhotoMetadata(takenAt: now))
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? SocialError, .selfieTooLarge(bytes: 40_001, limit: 40_000))
        }
    }

    // MARK: The badge on a photo (stage 8)

    func testOnlyTheAuthorPutsABadgeOnTheirOwnPost() async throws {
        let sync = sync()
        let id = try await sync.publishPhoto(Data(count: 10), metadata: PhotoMetadata(takenAt: now))
        let itemID = FeedItem.photoID(id)
        try await sync.setPostBadge(.earlyBird, on: itemID)
        var snap = await sync.snapshot()
        XCTAssertEqual(snap.posts.first { $0.id == itemID }?.badge, .earlyBird)

        // Someone else can't, on my post.
        do {
            _ = try await sync.simulateRemote { try $0.setPostBadge(.comeback, on: itemID, by: "sam") }
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? SocialError, .notYourPost)
        }
        // Nor can I on someone else's.
        snap = await sync.snapshot()
        let others = try XCTUnwrap(snap.posts.first { $0.memberID == "sam" })
        do {
            try await sync.setPostBadge(.earlyBird, on: others.id)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? SocialError, .notYourPost)
        }
        // Clearing it.
        try await sync.setPostBadge(nil, on: itemID)
        snap = await sync.snapshot()
        XCTAssertNil(snap.posts.first { $0.id == itemID }?.badge)
        // An unknown post.
        do {
            try await sync.setPostBadge(.earlyBird, on: "photo:nope")
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? SocialError, .itemNotInFeed("photo:nope"))
        }
    }

    func testAPostBadgeSurvivesEncoding() throws {
        let item = FeedItem(id: "photo:p", memberID: "alex", createdAt: now, kind: .photo(photoID: "p", sessionID: nil),
                            badge: .fullHouse)
        XCTAssertEqual(try JSONDecoder().decode(FeedItem.self, from: JSONEncoder().encode(item)), item)
        // A badge kind from a newer app is dropped, the post still loads.
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as! [String: Any]
        json["badge"] = "someFutureBadge"
        let back = try JSONDecoder().decode(FeedItem.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.badge)
        XCTAssertEqual(back.id, item.id)
    }

    // MARK: Worn badges (stage 8)

    func testWornBadgesOnMyMemberEntry() async throws {
        let sync = sync()
        try await sync.setWornBadges([.earlyBird, .perfectWeek])
        let me = try await sync.currentMember()
        XCTAssertEqual(me.wornBadges, [.earlyBird, .perfectWeek])
        do {
            try await sync.setWornBadges([.earlyBird, .perfectWeek, .comeback, .fullHouse])
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? SocialError, .tooManyWornBadges(limit: 3))
        }
        try await sync.setWornBadges([])
        let after = try await sync.currentMember()
        XCTAssertEqual(after.wornBadges, [])
    }

    // MARK: Signature strokes (stage 8)

    func testSigningWithStrokes() async throws {
        let sync = sync()   // Alex hasn't signed in the seed.
        let strokes = SignatureStrokes(strokes: [[.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.4)]])
        try await sync.signAgreement(strokes: strokes)
        let snap = await sync.snapshot()
        XCTAssertEqual(snap.signature("alex")?.strokes, strokes)
        // Old call: no strokes, still works (Riley signed long ago: a no-op).
        let riley = self.sync(as: "riley")
        try await riley.signAgreement()
    }

    // MARK: Retracting a summary ("Not on this week" undone, stage 7)

    func testUnpublishRemovesOnlyMySummaries() async throws {
        let sync = sync()
        let snap = await sync.snapshot()
        let mine = try XCTUnwrap(snap.summaries.last { $0.memberID == "alex" })
        try await sync.unpublish([mine.id])
        let after = await sync.snapshot()
        XCTAssertFalse(after.summaries.contains { $0.key == mine.key })
        XCTAssertEqual(after.summaries.count, snap.summaries.count - 1)
        // Unknown ids: nothing happens.
        try await sync.unpublish(["nope"])
        let again = await sync.snapshot()
        XCTAssertEqual(again.summaries.count, after.summaries.count)
    }

    func testANotOnSummarySyncsWithItsFlag() async throws {
        let sync = sync()
        var s = SessionSummary(id: "orgo-alex:20261221", memberID: "alex", classID: "orgo", classLabel: "Organic Chem",
                               scheduledStart: now.addingTimeInterval(4 * 86_400),
                               scheduledEnd: now.addingTimeInterval(4 * 86_400 + 4_500), minutesPresent: 0,
                               status: .unverified)
        s.notOnThisWeek = true
        try await sync.publish([s])
        let snap = await sync.snapshot()
        XCTAssertEqual(snap.summaries.first { $0.key == s.key }?.notOnThisWeek, true)
        // Every Crew gets the flag (the fan-out keeps it).
        XCTAssertTrue(CrewFanout.summary(s, photoVisible: false).notOnThisWeek)
    }

    // MARK: Fake data for the new screens (stage 4)

    func testTheFirstFakeCrewHasEverythingTheMockupsShow() async throws {
        let seed = SeedData.crews(now: now, calendar: calendar)[0]
        let snap = seed.snapshot
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        let friendsPosts = snap.posts.filter { $0.createdAt >= week.start && $0.memberID != "alex" }
        XCTAssertGreaterThanOrEqual(Set(friendsPosts.map(\.memberID)).count, 2, "photos I haven't seen")

        // Selfies come with some photos, and the fake service hands them out.
        XCTAssertFalse(seed.selfies.isEmpty)
        let sync = sync()
        let withSelfie = try XCTUnwrap(friendsPosts.compactMap { p -> String? in
            guard case .photo(let id, _, _) = p.kind, seed.selfies[id] != nil else { return nil }
            return id
        }.first)
        let selfie = try await sync.selfieData(withSelfie)
        XCTAssertEqual(selfie.map { Array($0.prefix(2)) }, [0xFF, 0xD8], "a JPEG")
        XCTAssertNoThrow(try PhotoBudget.check(main: Data(count: 1), selfie: selfie))

        // Reactions from several people on one photo, a comment with its reply.
        XCTAssertTrue(friendsPosts.contains { p in Set(snap.reactions.filter { $0.itemID == p.id }.map(\.memberID)).count >= 2 })
        XCTAssertTrue(snap.comments.contains { $0.isReply })
        // A vote I can still cast.
        let c = try XCTUnwrap(snap.cancellations.first)
        guard case .voting = snap.cancellationStatus(c, at: now) else { return XCTFail("vote open") }
        XCTAssertFalse(c.challenge?.votes.contains { $0.memberID == "alex" } ?? true)

        // The bet is signed by finger.
        XCTAssertFalse(snap.inTheBet(at: now).isEmpty)
        XCTAssertTrue(snap.signatures.allSatisfy { !($0.strokes?.isEmpty ?? true) })
        XCTAssertEqual(Set(snap.signatures.compactMap(\.strokes)).count, snap.signatures.count, "each their own")

        // Badges: worn ones are earned, at most three, and one is on a friend's photo.
        for m in snap.members where !m.wornBadges.isEmpty {
            let earned = Badges.earned(by: m.id, sessions: snap.summaries, terms: seed.terms, calendar: calendar,
                                       at: now, crew: snap.group.memberIDs)
            XCTAssertEqual(try WornBadges.validate(m.wornBadges, earned: earned), m.wornBadges, m.id)
        }
        XCTAssertFalse(snap.member("alex")?.wornBadges.isEmpty ?? true)
        XCTAssertGreaterThanOrEqual(snap.members.filter { !$0.wornBadges.isEmpty }.count, 2)
        XCTAssertTrue(friendsPosts.contains { $0.badge != nil })
    }

    func testTheFakeLabMeetsEveryTwoWeeksAndIsOffThisWeek() throws {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let labs = seed.summaries.filter { $0.classID == "chemlab" }.sorted { $0.scheduledStart < $1.scheduledStart }
        XCTAssertEqual(labs.count, 3)
        XCTAssertTrue(labs.allSatisfy { $0.memberID == "alex" })
        for (a, b) in zip(labs, labs.dropFirst()) {
            XCTAssertEqual(calendar.dateComponents([.day], from: a.scheduledStart, to: b.scheduledStart).day, 14)
        }
        XCTAssertEqual(labs.map(\.notOnThisWeek), [false, false, true])
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        XCTAssertTrue(week.contains(labs[2].scheduledStart))
        XCTAssertEqual(labs[2].scoringState(at: now), .cancelled)
        XCTAssertFalse(labs[2].isCancelled, "marked by me, not cancelled")

        // The fake timetable lists the week's classes, the lab too; "left" leaves the lab out.
        let mine = SeedData.scheduledClasses(memberID: "alex", in: week, now: now, calendar: calendar)
        XCTAssertTrue(mine.contains { $0.id == labs[2].id && $0.classLabel == labs[2].classLabel })
        XCTAssertEqual(mine.map(\.scheduledStart), mine.map(\.scheduledStart).sorted())
        let done = Set(seed.summaries.filter { $0.memberID == "alex" }.map(\.id))
        let left = mine.filter { !done.contains($0.id) }
        XCTAssertEqual(left.map(\.classID), ["calc2"], "Friday's Calculus")
        XCTAssertEqual(SeedData.classesLeftThisWeek(memberID: "alex", now: now, calendar: calendar), 1)
        // Next week the lab isn't on.
        let next = Scoring.weekInterval(containing: week.end, calendar: calendar)
        XCTAssertFalse(SeedData.scheduledClasses(memberID: "alex", in: next, now: now, calendar: calendar)
            .contains { $0.classID == "chemlab" })
    }

    func testTheSecondFakeCrewHasSomeoneOneClassAheadOfMe() throws {
        // From my first class of the week that isn't Calculus (Monday afternoon) on.
        let monday = Scoring.weekInterval(containing: now, calendar: calendar).start
        for hour in [17, 24 + 17, 48 + 12, 48 + 20, 72 + 16, 96 + 10, 96 + 22, 120 + 12, 144 + 21] {
            let t = try XCTUnwrap(calendar.date(byAdding: .hour, value: hour, to: monday))
            let crew = SeedData.crews(now: t, calendar: calendar)[1]
            let board = Scoring.weeklyLeaderboard(memberIDs: crew.group.memberIDs, sessions: crew.snapshot.summaries,
                                                  weekContaining: t, calendar: calendar, at: t)
            XCTAssertEqual(board.first { $0.memberID == "alex" }?.rank, 2, "\(t)")
            XCTAssertEqual(Motivation.entryAbove("alex", in: board)?.memberID, "jo", "\(t)")
            XCTAssertEqual(Motivation.classesBehindAbove("alex", in: board), 1, "\(t)")
        }
    }

    func testTenFakeCrews() throws {
        let crews = SeedData.crews(now: now, calendar: calendar, count: 10)
        XCTAssertEqual(crews.count, 10)
        XCTAssertEqual(CrewList.maxCrews, 10)
        XCTAssertEqual(Array(crews.prefix(2)), SeedData.crews(now: now, calendar: calendar), "the same first two")
        XCTAssertEqual(crews, SeedData.crews(now: now, calendar: calendar, count: 10), "stable")
        XCTAssertEqual(SeedData.crews(now: now, calendar: calendar, count: 99).count, 10)
        XCTAssertEqual(Set(crews.map(\.group.id)).count, 10)

        let mine = crews[0].summaries.filter { $0.memberID == "alex" }.map(\.key)
        var ranks: [String: Int] = [:], gaps: [String: Int] = [:], photoIDs: [String] = []
        for crew in crews.dropFirst() {
            let snap = crew.snapshot
            let ids = Set(crew.group.memberIDs), items = Set(crew.posts.map(\.id))
            XCTAssertEqual(crew.group.memberIDs, crew.members.map(\.id))
            XCTAssertEqual(crew.summaries.filter { $0.memberID == "alex" }.map(\.key), mine, "my attendance goes to every Crew")
            XCTAssertEqual(Set(crew.summaries.map(\.key)).count, crew.summaries.count, crew.group.name)
            XCTAssertTrue(crew.summaries.allSatisfy { ids.contains($0.memberID) })
            for post in crew.posts {
                XCTAssertTrue(ids.contains(post.memberID) && post.createdAt <= now)
                XCTAssertTrue(snap.hasVerifiedSeal(post), post.id)
                guard case .photo(let id, _, let caption) = post.kind else { return XCTFail("only photos") }
                XCTAssertEqual(try Captions.validate(caption), caption)
                photoIDs.append(id)
            }
            XCTAssertTrue(Set(crew.selfies.keys).isSubset(of: photoIDs), "a selfie always has its photo")
            for c in crew.comments {
                XCTAssertTrue(items.contains(c.itemID) && ids.contains(c.authorID))
                XCTAssertEqual(try Comments.validate(c.text), c.text)
                if let parent = c.replyToID {
                    XCTAssertEqual(snap.postAuthor(of: c.itemID), c.authorID)
                    XCTAssertNotEqual(snap.comment(parent)?.authorID, c.authorID)
                }
            }
            XCTAssertTrue(crew.reactions.allSatisfy { items.contains($0.itemID) && ids.contains($0.memberID) })
            let board = Scoring.weeklyLeaderboard(memberIDs: crew.group.memberIDs, sessions: snap.summaries,
                                                  weekContaining: now, calendar: calendar, at: now)
            ranks[crew.group.name] = board.first { $0.memberID == "alex" }?.rank
            gaps[crew.group.name] = Motivation.classesBehindAbove("alex", in: board)
        }
        XCTAssertEqual(Set(photoIDs).count, photoIDs.count, "photo ids are unique across Crews")
        // As in the mockup's long list (docs/design/screens/01-home-ten-crews-list.jpg).
        XCTAssertEqual(ranks, ["Lab Rats": 2, "Roomies": 1, "Track Team": 4, "Chem Study": 1, "Book Club": 3,
                               "Dorm 4B": 2, "Band": 5, "Soccer": 6, "Film Club": 1])
        XCTAssertEqual(gaps, ["Lab Rats": 1, "Track Team": 2, "Book Club": 1, "Dorm 4B": 1, "Band": 2, "Soccer": 1])
        // Some have new photos, some none.
        XCTAssertGreaterThanOrEqual(crews.filter { !$0.posts.isEmpty }.count, 4)
        XCTAssertGreaterThanOrEqual(crews.filter { $0.posts.isEmpty }.count, 3)
    }

    func testEveryFakeCrewLoadsInFakeSyncAllWeek() async throws {
        let monday = Scoring.weekInterval(containing: now, calendar: calendar).start
        for hours in stride(from: 0, to: 7 * 24, by: 13) {
            let t = monday.addingTimeInterval(Double(hours) * 3600)
            for crew in SeedData.crews(now: t, calendar: calendar, count: 10) {
                let sync = FakeSync(seed: crew, calendar: calendar, now: { t })
                let me = try await sync.currentMember()
                XCTAssertEqual(me.id, "alex")
                let snap = await sync.snapshot()
                XCTAssertEqual(snap.group.name, crew.group.name)
                XCTAssertTrue(snap.reactions.allSatisfy { $0.createdAt <= t })
                XCTAssertTrue(snap.comments.allSatisfy { $0.createdAt <= t })
                XCTAssertNotNil(snap.recap(.week, containing: t, terms: crew.terms, at: t, calendar: calendar))
            }
        }
    }
}
