import XCTest
import ClassDomain
@testable import ClassSync

/// Fix round 1 of the stage 4-8 contract: the author's drawn signature, the badge's place on a photo,
/// what a Crew that isn't on screen may do, and "Not on this week" in the fake data.
final class ContractFixTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    /// Thursday 17 Dec 2026, 16:00 New York.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }
    private let strokes = SignatureStrokes(strokes: [[.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.4)]])
    private let other = SignatureStrokes(strokes: [[.init(x: 0.3, y: 0.2), .init(x: 0.6, y: 0.8)]])

    private func newCrew(_ ids: [String] = ["a", "b"]) -> GroupSnapshot {
        GroupSnapshot(group: FriendGroup(id: "g", name: "G", memberIDs: ids, agreement: ""),
                      members: ids.map { Member(id: $0, displayName: $0) }, summaries: [])
    }

    private func throwsSocial<T>(_ expected: SocialError, _ body: () throws -> T, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? SocialError, expected, line: line) }
    }

    // MARK: 1. The author signs by finger

    func testTheFirstBetCarriesItsAuthorsDrawing() throws {
        var s = newCrew()
        try s.propose(id: "p", change: .agreement(text: "Loser buys pizza"), by: "a", strokes: strokes, at: now, calendar: calendar)
        XCTAssertEqual(s.signature("a")?.strokes, strokes)
        XCTAssertEqual(s.proposal("p")?.outcome, .agreed)
        // The old call: signed by date only.
        var plain = newCrew()
        try plain.propose(id: "p", change: .agreement(text: "Loser buys pizza"), by: "a", at: now, calendar: calendar)
        XCTAssertNotNil(plain.signature("a"))
        XCTAssertNil(plain.signature("a")?.strokes)
    }

    func testADrawingIsNeverDroppedSilently() throws {
        var s = newCrew()
        try s.propose(id: "p", change: .agreement(text: "Loser buys pizza"), by: "a", at: now, calendar: calendar)
        // Signed already: a new drawing can't be stored, so it says so. Without one it stays a no-op.
        let before = s
        throwsSocial(.alreadySigned) { try s.signAgreement(by: "a", strokes: strokes, at: now, calendar: calendar) }
        throwsSocial(.alreadySigned) {
            try s.propose(id: "q", change: .agreement(text: "Loser sings"), by: "a", strokes: strokes, at: now, calendar: calendar)
        }
        XCTAssertEqual(s, before, "nothing changed")
        XCTAssertNil(try s.signAgreement(by: "a", at: now, calendar: calendar))
        XCTAssertNil(try s.signAgreement(by: "a", strokes: SignatureStrokes(strokes: []), at: now, calendar: calendar))
    }

    func testProposingAChangeWithADrawingAlsoSignsMeIn() throws {
        var s = newCrew(["a", "b", "c"])
        try s.propose(id: "p", change: .agreement(text: "Loser buys pizza"), by: "a", at: now, calendar: calendar)
        try s.propose(id: "q", change: .agreement(text: "Loser sings"), by: "b", strokes: strokes, at: now, calendar: calendar)
        XCTAssertEqual(s.signature("b")?.strokes, strokes)
        XCTAssertEqual(s.voters(for: s.proposal("q")!), ["a", "b"].sorted())
        XCTAssertEqual(s.proposal("q")?.isOpen, true, "a still has to accept")
        // Without a drawing, proposing doesn't sign anyone in.
        try s.propose(id: "r", change: .agreement(text: "Loser dances"), by: "c", at: now, calendar: calendar)
        XCTAssertNil(s.signature("c"))
    }

    func testARefusedProposalSignsNobody() throws {
        var s = newCrew()
        try s.propose(id: "p", change: .agreement(text: "Loser buys pizza"), by: "a", at: now, calendar: calendar)
        throwsSocial(.invalidAgreement(.empty)) {
            try s.propose(id: "q", change: .agreement(text: "  "), by: "b", strokes: strokes, at: now, calendar: calendar)
        }
        XCTAssertNil(s.signature("b"))
    }

    func testFakeSyncProposesWithADrawing() async throws {
        let now = self.now
        let sync = FakeSync(currentMember: Member(id: "a", displayName: "A"), group: newCrew().group,
                            members: newCrew().members, calendar: calendar, now: { now })
        _ = try await sync.proposeAgreement("Loser buys pizza", strokes: strokes)
        let snap = await sync.snapshot()
        XCTAssertEqual(snap.signature("a")?.strokes, strokes)
        do {
            try await sync.signAgreement(strokes: other)
            XCTFail("should throw")
        } catch { XCTAssertEqual(error as? SocialError, .alreadySigned) }
    }

    // MARK: 5. Where the badge sits

    func testBadgePosition() throws {
        XCTAssertEqual(BadgePosition(x: -1, y: 3), BadgePosition(x: 0, y: 1), "kept on the photo")
        XCTAssertEqual(BadgePosition(x: .nan, y: 0.5), BadgePosition(x: BadgePosition.defaultCorner.x, y: 0.5))
        let p = BadgePosition(x: 0.77641, y: 0.5321)
        XCTAssertEqual(try JSONDecoder().decode(BadgePosition.self, from: JSONEncoder().encode(p)), p)

        var s = newCrew()
        try s.addPost(FeedItem(id: "photo:p", memberID: "a", createdAt: now, kind: .photo(photoID: "p", sessionID: nil)))
        var item = try s.setPostBadge(.comeback, at: p, on: "photo:p", by: "a")
        XCTAssertEqual(item.badgePosition, p)
        XCTAssertEqual(item.shownBadgePosition, p)
        XCTAssertEqual(try JSONDecoder().decode(FeedItem.self, from: JSONEncoder().encode(item)), item)
        item = try s.setPostBadge(.comeback, on: "photo:p", by: "a")
        XCTAssertNil(item.badgePosition)
        XCTAssertEqual(item.shownBadgePosition, .defaultCorner)
        _ = try s.setPostBadge(.comeback, at: p, on: "photo:p", by: "a")
        item = try s.setPostBadge(nil, at: p, on: "photo:p", by: "a")
        XCTAssertNil(item.badge)
        XCTAssertNil(item.badgePosition, "goes with the badge")
    }

    func testPostsWithoutOrWithADamagedPositionLoad() throws {
        let item = FeedItem(id: "photo:p", memberID: "a", createdAt: now, kind: .photo(photoID: "p", sessionID: nil),
                            badge: .comeback, badgePosition: BadgePosition(x: 0.2, y: 0.3))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        json["badgePosition"] = "left"
        var back = try JSONDecoder().decode(FeedItem.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.badgePosition)
        XCTAssertEqual(back.badge, .comeback)
        json["badgePosition"] = nil
        back = try JSONDecoder().decode(FeedItem.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.badgePosition)
    }

    // MARK: 11. A Crew that isn't on screen

    func testCommandsNeedTheirPartLoaded() throws {
        var s = SeedData.crews(now: now, calendar: calendar)[0].snapshot
        let item = try XCTUnwrap(s.feedItems(at: now, calendar: calendar).first { $0.memberID != "alex" && $0.id.hasPrefix("photo:") })
        let vote = try XCTUnwrap(s.cancellations.first)
        let comment = try XCTUnwrap(s.comments.first)
        s.loaded = []
        let before = s
        throwsSocial(.notLoaded) { try s.react("🔥", to: item.id, by: "alex", at: now, calendar: calendar) }
        throwsSocial(.notLoaded) { try s.unreact("🔥", from: item.id, by: "alex", at: now) }
        throwsSocial(.notLoaded) { try s.toggleReaction("🔥", on: item.id, by: "alex", at: now, calendar: calendar) }
        throwsSocial(.notLoaded) { try s.comment(id: "c", text: "hi", on: item.id, by: "alex", at: now, calendar: calendar) }
        throwsSocial(.notLoaded) { try s.reply(id: "c", text: "hi", to: comment.id, by: "alex", at: now, calendar: calendar) }
        throwsSocial(.notLoaded) { try s.editComment(comment.id, text: "hi", by: comment.authorID, at: now) }
        throwsSocial(.notLoaded) { try s.deleteComment(comment.id, by: comment.authorID, at: now) }
        throwsSocial(.notLoaded) { try s.reportComment(comment.id, by: "alex", at: now) }
        // Without the proposals and signatures a Crew looks as if it had no bet.
        throwsSocial(.notLoaded) {
            try s.propose(id: "p", change: .agreement(text: "Mine"), by: "alex", at: now, calendar: calendar)
        }
        throwsSocial(.notLoaded) { try s.signAgreement(by: "alex", at: now, calendar: calendar) }
        throwsSocial(.notLoaded) { try s.acceptProposal("p", by: "alex", at: now, calendar: calendar) }
        throwsSocial(.notLoaded) { try s.declineProposal("p", by: "alex", at: now) }
        XCTAssertEqual(s, before)
        // The vote works from the light set.
        XCTAssertNoThrow(try s.voteOnCancellation(vote.id, keep: true, by: "alex", at: now))
        s.loaded = .conversations
        XCTAssertNoThrow(try s.react("🔥", to: item.id, by: "alex", at: now, calendar: calendar))
    }

    func testFakePhotoIDsAreUniqueAcrossCrews() async throws {
        let now = self.now
        var ids: [String] = []
        for seed in SeedData.crews(now: now, calendar: calendar, count: 3) {
            let sync = FakeSync(seed: seed, calendar: calendar, now: { now })
            ids.append(try await sync.publishPhoto(Data([1]), metadata: PhotoMetadata(takenAt: now)))
        }
        XCTAssertEqual(Set(ids).count, 3, "the app caches images by photo id")
    }

    // MARK: 9. "Not on this week" in the fake data

    func testMarkingAFakeClass() async throws {
        let now = self.now
        let seed = SeedData.crews(now: now, calendar: calendar)[0]
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        let classes = SeedData.scheduledClasses(memberID: "alex", in: week, now: now, calendar: calendar)
        let lab = try XCTUnwrap(classes.first { $0.classID == "chemlab" })
        let calc = try XCTUnwrap(classes.last { $0.classID == "calc2" })
        XCTAssertTrue(lab.notOnThisWeek)
        XCTAssertFalse(calc.notOnThisWeek)
        XCTAssertTrue(calc.canChangeNotOn(at: now))
        XCTAssertFalse(calc.canChangeNotOn(at: calc.scheduledEnd))

        let sync = FakeSync(seed: seed, calendar: calendar, now: { now })
        try await sync.publish([calc.notOnSummary(memberID: "alex", at: now)])
        try await sync.unpublish([lab.id])
        let snap = await sync.snapshot()
        XCTAssertEqual(snap.notOnIDs(of: "alex"), [calc.id])

        // Home recomputes the seed as the day goes on: the marks come along.
        let mine = SeedData.applyingNotOn(of: "alex", from: snap, to: seed.summaries)
        XCTAssertEqual(Set(mine.filter { $0.memberID == "alex" && $0.notOnThisWeek }.map(\.id)), [calc.id])
        XCTAssertFalse(mine.contains { $0.id == lab.id })
        XCTAssertEqual(mine.filter { $0.memberID != "alex" }, seed.summaries.filter { $0.memberID != "alex" })
        XCTAssertEqual(SeedData.classesLeftThisWeek(memberID: "alex", now: now, calendar: calendar, notOn: [calc.id]), 1,
                       "the lab is back, Calculus is off")
    }

    // MARK: 2. Writes waiting for the server

    private var photo: PendingWrite {
        PendingWrite(photoID: "a_1", metadata: PhotoMetadata(sessionID: "s", classID: "c", takenAt: now, caption: "hi"),
                     hasPost: true)
    }

    func testARefusedPhotoIsSentAgainWithoutTheSelfieAndThenGivenUp() throws {
        XCTAssertEqual(photo.next(after: .stored), .done)
        XCTAssertEqual(photo.next(after: .unknown), .wait, "offline, or still queued")
        guard case .resend(let second) = photo.next(after: .missing) else { return XCTFail("again") }
        XCTAssertEqual(second.id, photo.id, "the same doc ids: never a second post")
        XCTAssertEqual(second.payload, photo.payload)
        XCTAssertEqual(second.tries, 2)
        guard case .resend(let third) = second.next(after: .missing) else { return XCTFail("once more") }
        XCTAssertEqual(third.next(after: .missing), .giveUp)
        XCTAssertEqual(third.next(after: .stored), .done)
    }

    func testARefusedNotOnFlagIsPublishedAgain() {
        let flag = PendingWrite(notOnSummaryID: "bio:20261218")
        XCTAssertEqual(flag.next(after: .missing), .publishAgain)
        XCTAssertEqual(flag.next(after: .stored), .done)
        XCTAssertEqual(flag.next(after: .unknown), .wait)
    }

    func testAWriteIMayNotLookUpIsForgottenInTheEnd() throws {
        for first in [photo, PendingWrite(notOnSummaryID: "bio:20261218")] {
            var write = first
            for n in 1..<PendingWrite.maxDenials {
                guard case .askAgain(let next) = write.next(after: .denied) else { return XCTFail("ask \(n)") }
                XCTAssertEqual(next.payload, first.payload)
                XCTAssertEqual(next.tries, first.tries, "being refused a look isn't a refused write")
                write = try JSONDecoder().decode(PendingWrite.self, from: JSONEncoder().encode(next))   // relaunched
            }
            XCTAssertEqual(write.next(after: .denied), .drop, "bounded")
            XCTAssertEqual(write.next(after: .unknown), .wait, "offline never uses it up")
            XCTAssertEqual(write.next(after: .stored), .done)
        }
        guard case .askAgain(let asked) = photo.next(after: .denied) else { return XCTFail("ask again") }
        XCTAssertNil(asked.retried.denials, "sent again: counted from the start")
    }

    func testAPendingWriteSavedBeforeDenialsWereCountedStillLoads() throws {
        let data = try JSONEncoder().encode(photo)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("denials"), "same shape as before")
        XCTAssertEqual(try JSONDecoder().decode(PendingWrite.self, from: data), photo)
    }

    func testPendingSignaturesAndProposalsKeepOnlyTheReducedWrite() throws {
        let signed = AgreementSignature(memberID: "a", signedAt: now, effectiveFrom: now.addingTimeInterval(86_400), strokes: strokes)
        guard case .signature(let s) = PendingWrite(signature: signed).payload else { return XCTFail("signature") }
        XCTAssertNil(s.strokes)
        XCTAssertEqual(s.effectiveFrom, signed.effectiveFrom)
        let p = SettingProposal(id: "a_p", proposerID: "a", createdAt: now, change: .agreement(text: "Pizza"), acceptedBy: ["a"])
        let old = SettingProposal(id: "b_p", proposerID: "b", createdAt: now, change: .agreement(text: "Sushi"), acceptedBy: ["b"],
                                  outcome: .superseded, closedAt: now)
        let write = PendingWrite(proposal: p, superseded: [old], signature: signed)
        guard case .proposal(let got, let superseded, let sig) = write.payload else { return XCTFail("proposal") }
        XCTAssertEqual(got, p)
        XCTAssertEqual(superseded, [old])
        XCTAssertNil(sig.strokes)

        var all = PendingWrites()
        for w in [photo, write, PendingWrite(signature: signed), PendingWrite(notOnSummaryID: "bio:1")] { all.put(w) }
        XCTAssertEqual(all.entries.count, 4)
        let back = try JSONDecoder().decode(PendingWrites.self, from: JSONEncoder().encode(all))
        XCTAssertEqual(back, all, "survives a relaunch")
        all.put(photo.retried)
        XCTAssertEqual(all.entries.count, 4, "replaced, not added")
        XCTAssertEqual(all.entry(photo.id)?.tries, 2)
        all.remove(photo.id)
        XCTAssertNil(all.entry(photo.id))
    }

    // MARK: The season's own page

    func testAProposedSeasonWaitsForTheOthers() throws {
        var s = newCrew(["a", "b"])
        XCTAssertFalse(s.isWaiting(.season, for: "b", at: now))
        let season = Season(id: "fall", name: "Fall", start: now, end: now.addingTimeInterval(100 * 86_400))
        try s.propose(id: "p", change: .season(season), by: "a", at: now, calendar: calendar)
        XCTAssertTrue(s.isWaiting(.season, for: "b", at: now))
        XCTAssertFalse(s.isWaiting(.season, for: "a", at: now), "it's mine")
        XCTAssertFalse(s.isWaiting(.agreement, for: "b", at: now))
        XCTAssertFalse(s.isWaiting(.season, for: nil, at: now))
    }
}
