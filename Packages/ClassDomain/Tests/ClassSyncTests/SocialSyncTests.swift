import XCTest
import ClassDomain
import ClassSync

private func newYorkCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    return calendar
}

final class SeedSocialTests: XCTestCase {
    let calendar = newYorkCalendar()
    /// Thursday 17 Dec 2026, 16:00 New York.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }

    func testSeededSocialHistoryForTheCurrentWeek() throws {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let snap = seed.snapshot
        let feed = snap.feed(at: now, calendar: calendar)
        let kinds = feed.map(\.item.kind)

        XCTAssertGreaterThanOrEqual(kinds.filter { if case .photo = $0 { return true }; return false }.count, 3)
        XCTAssertTrue(kinds.contains(.cancellation(cancellationID: "seed-cancellation-1")))
        XCTAssertTrue(kinds.contains(.seasonChanged(proposalID: "seed-proposal-season")))
        // Casey missed a class this week: the board counts it, the feed shows nothing about it.
        XCTAssertTrue(snap.summaries.contains {
            $0.memberID == "casey" && $0.scoringState(at: now) == .counted(attended: false)
        })
        XCTAssertEqual(Set(kinds.map(\.typeName)).subtracting(["photo", "cancellation", "agreementChanged", "seasonChanged"]),
                       [], "only photos and system posts")

        // Photo posts carry captions; comments include a deleted, a reported and an edited one,
        // and the photographers' replies.
        XCTAssertTrue(feed.contains { if case .photo(_, _, let caption?) = $0.item.kind { return !caption.isEmpty }; return false })
        XCTAssertTrue(snap.comments.contains { $0.isDeleted })
        XCTAssertTrue(snap.comments.contains { $0.isReported })
        XCTAssertTrue(snap.comments.contains { $0.isEdited })
        XCTAssertTrue(feed.contains { $0.threads.contains { $0.reply != nil } })
        XCTAssertTrue(feed.contains { $0.reactions.contains { $0.emoji == "😂" } }, "teasing emoji are fine on photos")

        // The bet: Sam, Riley and Casey are in; Jordan signed this week (in from Monday); Alex
        // hasn't signed. The pending agreement proposal waits on Jordan, the one signer left.
        let settings = snap.settings(at: now)
        XCTAssertEqual(settings.agreement.text, seed.group.agreement)
        XCTAssertEqual(snap.inTheBet(at: now), ["sam", "riley", "casey"])
        XCTAssertEqual(snap.signers, ["sam", "riley", "casey", "jordan"])
        XCTAssertNil(snap.signature("alex"))
        XCTAssertEqual(snap.inTheBet(at: Scoring.weekInterval(containing: now, calendar: calendar).end),
                       ["sam", "riley", "casey", "jordan"])
        XCTAssertEqual(settings.open.map(\.id), ["seed-proposal-agreement"])
        XCTAssertEqual(snap.waitingOn(settings.open[0]), ["jordan"])
        // The agreed season starts next Monday.
        let nextMonday = Scoring.weekInterval(containing: now, calendar: calendar).end
        XCTAssertNil(settings.season)
        XCTAssertEqual(settings.upcoming.map(\.id), ["seed-proposal-season"])
        XCTAssertEqual(snap.settings(at: nextMonday).season?.name, "Second semester")

        // A challenged cancellation with votes in progress; the session is excluded meanwhile.
        let c = try XCTUnwrap(snap.cancellation("seed-cancellation-1"))
        guard case .voting(let tally) = snap.cancellationStatus(c, at: now) else { return XCTFail("vote should be open") }
        XCTAssertEqual(tally.eligible, 4)
        XCTAssertEqual(tally.keep, 1)
        XCTAssertEqual(tally.overturn, 1)
        if let s = snap.summaries.first(where: { $0.key == c.sessionKey }) { XCTAssertTrue(s.isCancelled) }
        XCTAssertTrue(seed.summaries.first { $0.key == c.sessionKey }?.isCancelled ?? true, "seed summaries agree")
    }

    /// Every seeded object obeys the live rules, whatever time of the week the seed is made.
    func testSeedObeysTheRulesAllWeek() throws {
        let monday = Scoring.weekInterval(containing: now, calendar: calendar).start
        for hours in stride(from: 0, through: 7 * 24 - 1, by: 5) {
            let t = monday.addingTimeInterval(Double(hours) * 3600 + 17 * 60)
            let seed = SeedData.generate(now: t, calendar: calendar)
            let snap = seed.snapshot
            let visible = Set(snap.feedItems(at: t, calendar: calendar).map(\.id))
            // Last week's posts (for the recap) are kept but out of this week's feed.
            let lastWeek = Set(snap.posts.filter { $0.createdAt < monday }.map(\.id))
            for c in snap.comments where !lastWeek.contains(c.itemID) {
                XCTAssertEqual(try Comments.validate(c.text), c.text, "\(t)")
                XCTAssertTrue(visible.contains(c.itemID), "comment on a visible item at \(t)")
                XCTAssertLessThanOrEqual(c.createdAt, t)
                let earlier = snap.comments.filter { ($0.createdAt, $0.id) < (c.createdAt, c.id) }
                if let parentID = c.replyToID {
                    let parent = try XCTUnwrap(snap.comment(parentID))
                    XCTAssertNoThrow(try Comments.reply(id: c.id, text: c.text, to: parent, by: c.authorID,
                                                        postAuthorID: snap.postAuthor(of: c.itemID),
                                                        existing: earlier, at: c.createdAt), "\(t)")
                } else {
                    XCTAssertNoThrow(try Comments.make(id: c.id, text: c.text, itemID: c.itemID, authorID: c.authorID,
                                                       existing: earlier, at: c.createdAt), "one per person, \(t)")
                }
            }
            for p in snap.posts {
                guard case .photo(_, _, let caption) = p.kind else { continue }
                XCTAssertEqual(try Captions.validate(caption), caption)
            }
            for c in snap.comments where lastWeek.contains(c.itemID) {
                XCTAssertEqual(try Comments.validate(c.text), c.text, "\(t)")
                XCTAssertLessThan(c.createdAt, monday)
            }
            for r in snap.reactions where !lastWeek.contains(r.itemID) {
                XCTAssertEqual(try Reactions.validate(emoji: r.emoji), r.emoji)
                XCTAssertTrue(visible.contains(r.itemID), "reaction on a visible item at \(t)")
                XCTAssertLessThanOrEqual(r.createdAt, t)
            }
            XCTAssertEqual(Set(snap.reactions.map(\.id)).count, snap.reactions.count)
            XCTAssertEqual(Set(snap.comments.map(\.id)).count, snap.comments.count)
            for p in snap.posts where !lastWeek.contains(p.id) {
                XCTAssertTrue(visible.contains(p.id), "photo post visible at \(t)")
            }
            for c in snap.cancellations {
                XCTAssertNoThrow(try Cancellations.post(
                    id: c.id, sessionID: c.sessionID, classID: c.classID, classLabel: c.classLabel,
                    scheduledStart: c.scheduledStart, scheduledEnd: c.scheduledEnd, note: c.note, by: c.posterID,
                    memberIDs: snap.group.memberIDs, existing: [], at: c.postedAt), "\(t)")
                guard case .voting = snap.cancellationStatus(c, at: t) else { return XCTFail("vote open at \(t)") }
            }
            XCTAssertEqual(snap.settings(at: t).open.count, 1)
        }
    }
}

final class FakeSyncSocialTests: XCTestCase {
    let calendar = newYorkCalendar()
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }

    private func makeSync(as member: String = "alex") -> FakeSync {
        let now = self.now
        return FakeSync(seed: SeedData.generate(now: now, calendar: calendar), currentMemberID: member,
                        calendar: calendar, now: { now })
    }

    private func expect(_ expected: SocialError, file: StaticString = #filePath, line: UInt = #line,
                        _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? SocialError, expected, file: file, line: line)
        }
    }

    func testReactAndUnreact() async throws {
        let sync = makeSync()
        let snap = await sync.snapshot()
        let item = snap.feedItems(at: now, calendar: calendar)[0].id

        var stream = await sync.observeGroup().makeAsyncIterator()
        _ = await stream.next()
        try await sync.react("🦄", to: item)
        let after = await stream.next()
        XCTAssertTrue(after?.reactions.contains { $0.itemID == item && $0.memberID == "alex" && $0.emoji == "🦄" } ?? false)
        try await sync.react("🦄", to: item) // no-op
        try await sync.unreact("🦄", from: item)
        try await sync.unreact("🦄", from: item) // no-op
        let final = await sync.snapshot()
        XCTAssertEqual(final.reactions, snap.reactions)

        await expect(.invalidEmoji("lol")) { try await sync.react("lol", to: item) }
        await expect(.itemNotInFeed("photo:nope")) { try await sync.react("🔥", to: "photo:nope") }
    }

    func testToggleThroughTheSharedReducer() async throws {
        let sync = makeSync()
        let item = await sync.snapshot().feedItems(at: now, calendar: calendar)[0].id
        let now = self.now, calendar = self.calendar
        let first = try await sync.simulateRemote { try $0.toggleReaction("🎉", on: item, by: "sam", at: now, calendar: calendar) }
        guard case .added = first else { return XCTFail() }
        let second = try await sync.simulateRemote { try $0.toggleReaction("🎉", on: item, by: "sam", at: now, calendar: calendar) }
        guard case .removed = second else { return XCTFail() }
    }

    func testCommentDeleteReport() async throws {
        let sync = makeSync()
        let start = await sync.snapshot()
        let item = try XCTUnwrap(start.feedItems(at: now, calendar: calendar)
            .first { start.myComment(on: $0.id, by: "alex") == nil }).id
        let c = try await sync.comment("  big   week 🔥🔥 ", on: item)
        XCTAssertEqual(c.text, "big week 🔥🔥")
        XCTAssertEqual(c.authorID, "alex")

        await expect(.alreadyCommented(c.id)) { _ = try await sync.comment("one more", on: item) }

        try await sync.editComment(c.id, text: "huge week 🔥")
        var edited = await sync.snapshot().comment(c.id)
        XCTAssertEqual(edited?.text, "huge week 🔥")
        XCTAssertEqual(edited?.editedAt, now)
        await expect(.invalidComment(.containsLink)) { try await sync.editComment(c.id, text: "see foo.com") }
        await expect(.invalidComment(.tooManyWords(count: 11, limit: 10))) {
            try await sync.editComment(c.id, text: "a b c d e f g h i j k")
        }
        edited = await sync.snapshot().comment(c.id)
        XCTAssertEqual(edited?.text, "huge week 🔥", "a refused edit changes nothing")

        // Sam can't delete Alex's comment, but can report it.
        let now = self.now
        await expect(.notCommentAuthor) {
            _ = try await sync.simulateRemote { try $0.deleteComment(c.id, by: "sam", at: now) }
        }
        _ = try await sync.simulateRemote { try $0.reportComment(c.id, by: "sam", at: now) }
        try await sync.reportComment(c.id) // the author may report too; harmless
        var snap = await sync.snapshot()
        XCTAssertEqual(snap.comments.first { $0.id == c.id }?.reports.map(\.memberID), ["sam", "alex"])

        try await sync.deleteComment(c.id)
        snap = await sync.snapshot()
        XCTAssertTrue(snap.comments.first { $0.id == c.id }?.isDeleted ?? false)
        XCTAssertFalse(snap.feed(at: now, calendar: calendar).flatMap(\.comments).contains { $0.id == c.id })
        await expect(.commentDeleted) { try await sync.deleteComment(c.id) }
        await expect(.alreadyCommented(c.id)) { _ = try await sync.comment("back again", on: item) }
        await expect(.commentNotFound("nope")) { try await sync.reportComment("nope") }
    }

    func testOnlyThePhotographerRepliesOncePerComment() async throws {
        let sync = makeSync()
        let now = self.now, calendar = self.calendar
        let photo = try await sync.publishPhoto(Data([1]), metadata: PhotoMetadata(sessionID: "s", classID: "calc2",
                                                                                  takenAt: now.addingTimeInterval(-60)))
        let item = FeedItem.photoID(photo)
        let sams = try await sync.simulateRemote {
            try $0.comment(id: "sam-1", text: "who are you 😂", on: item, by: "sam", at: now, calendar: calendar)
        }
        // Riley isn't the photographer.
        await expect(.notPostAuthor) {
            _ = try await sync.simulateRemote {
                try $0.reply(id: "riley-r", text: "lol", to: sams.id, by: "riley", at: now, calendar: calendar)
            }
        }
        let reply = try await sync.reply("someone has to 💅", to: sams.id)
        XCTAssertEqual(reply.replyToID, sams.id)
        await expect(.alreadyReplied(sams.id)) { _ = try await sync.reply("again", to: sams.id) }
        // My own comment on my own post takes no reply from me.
        let mine = try await sync.comment("best seat", on: item)
        await expect(.cannotReplyToThat) { _ = try await sync.reply("me again", to: mine.id) }

        let afterReply = await sync.snapshot()
        let entry = try XCTUnwrap(afterReply.feed(at: now, calendar: calendar).first { $0.id == item })
        XCTAssertEqual(Set(entry.threads.map(\.comment.id)), [sams.id, mine.id], "the reply is no thread of its own")
        XCTAssertEqual(entry.threads.first { $0.id == sams.id }?.reply?.id, reply.id)
        XCTAssertNil(entry.threads.first { $0.id == mine.id }?.reply)

        // System posts take no replies, not even from whoever posted them.
        let cancellationItem = FeedItem.cancellationID("seed-cancellation-1")
        let alexOnIt = try XCTUnwrap(afterReply.myComment(on: cancellationItem, by: "alex"))
        await expect(.notPostAuthor) {
            _ = try await sync.simulateRemote {
                try $0.reply(id: "casey-r", text: "it was!", to: alexOnIt.id, by: "casey", at: now, calendar: calendar)
            }
        }
    }

    func testTeasingReactionsWorkOnEveryKindOfPost() async throws {
        let sync = makeSync()
        for item in await sync.snapshot().feedItems(at: now, calendar: calendar) {
            try await sync.react("😂", to: item.id)
        }
        let snap = await sync.snapshot()
        for entry in snap.feed(at: now, calendar: calendar) {
            XCTAssertTrue(entry.reactions.contains { $0.emoji == "😂" && $0.includes("alex") }, entry.id)
        }
    }

    func testAgreementNeedsEveryoneInTheBetThenWaitsForMonday() async throws {
        let sync = makeSync()
        let now = self.now, calendar = self.calendar
        // Alex hasn't signed: not in the bet, so no vote.
        await expect(.notInTheBet) { try await sync.acceptProposal("seed-proposal-agreement") }
        await expect(.notInTheBet) { try await sync.declineProposal("seed-proposal-agreement") }
        // Alex signs (in from next Monday) and becomes a voter, so the proposal now waits on Alex too.
        try await sync.signAgreement()
        try await sync.signAgreement() // no-op
        var snap = await sync.snapshot()
        XCTAssertEqual(snap.signature("alex")?.effectiveFrom, Scoring.weekInterval(containing: now, calendar: calendar).end)
        XCTAssertFalse(snap.inTheBet(at: now).contains("alex"))
        XCTAssertEqual(snap.waitingOn(snap.proposal("seed-proposal-agreement")!), ["jordan", "alex"])
        try await sync.acceptProposal("seed-proposal-agreement")
        snap = await sync.snapshot()
        XCTAssertEqual(snap.proposal("seed-proposal-agreement")?.outcome, .open)
        _ = try await sync.simulateRemote {
            try $0.acceptProposal("seed-proposal-agreement", by: "jordan", at: now, calendar: calendar)
        }
        snap = await sync.snapshot()
        let nextMonday = Scoring.weekInterval(containing: now, calendar: calendar).end
        XCTAssertEqual(snap.proposal("seed-proposal-agreement")?.effectiveFrom, nextMonday)
        XCTAssertEqual(snap.settings(at: now).agreement.text, snap.group.agreement, "locked for this week")
        XCTAssertNotEqual(snap.settings(at: nextMonday).agreement.text, snap.group.agreement)
        XCTAssertTrue(snap.feedItems(at: now, calendar: calendar).contains {
            $0.kind == .agreementChanged(proposalID: "seed-proposal-agreement")
        })
        await expect(.proposalClosed("seed-proposal-agreement")) { try await sync.declineProposal("seed-proposal-agreement") }
    }

    func testNewProposalsAndDecline() async throws {
        let sync = makeSync()
        let p = try await sync.proposeAgreement("Loser carries everyone's bags 🎒")
        XCTAssertEqual(p.acceptedBy, ["alex"])
        var snap = await sync.snapshot()
        XCTAssertEqual(snap.proposal("seed-proposal-agreement")?.outcome, .superseded)
        try await sync.declineProposal(p.id)
        snap = await sync.snapshot()
        XCTAssertEqual(snap.proposal(p.id)?.outcome, .declined)

        let s = try await sync.proposeSeason(nil)
        XCTAssertEqual(s.change, .season(nil))
        await expect(.invalidAgreement(.empty)) { _ = try await sync.proposeAgreement("  ") }
        await expect(.proposalNotFound("x")) { try await sync.acceptProposal("x") }
    }

    func testCancellationChallengeAndVoteChangeScoring() async throws {
        let sync = makeSync()
        let now = self.now, calendar = self.calendar
        let snap = await sync.snapshot()
        // Alex's most recent session this week.
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        let mine = try XCTUnwrap(snap.summaries.last { $0.memberID == "alex" && !$0.isTest && !$0.isCancelled
            && !$0.notOnThisWeek && $0.scheduledStart >= week.start })
        let before = Scoring.score(for: "alex", sessions: snap.summaries, in: week, at: now)

        let c = try await sync.postCancellation(CancellationRequest(session: mine, note: "Room flooded 🌊"))
        var after = await sync.snapshot()
        XCTAssertTrue(after.summaries.first { $0.key == mine.key }!.isCancelled)
        XCTAssertEqual(Scoring.score(for: "alex", sessions: after.summaries, in: week, at: now).countedCount,
                       before.countedCount - 1)
        await expect(.duplicateCancellation(mine.id)) { _ = try await sync.postCancellation(CancellationRequest(session: mine)) }
        await expect(.cannotChallengeOwnCancellation) { try await sync.challengeCancellation(c.id, reason: nil) }

        // Republishing my summary can't sneak the session back in.
        var republished = mine
        republished.isCancelled = false
        try await sync.publish([republished])
        after = await sync.snapshot()
        XCTAssertTrue(after.summaries.first { $0.key == mine.key }!.isCancelled)

        // Sam challenges, Riley and Casey agree: 3 of 4 eligible → overturned, counts again.
        _ = try await sync.simulateRemote { try $0.challengeCancellation(c.id, reason: "lol no", by: "sam", at: now) }
        await expect(.posterCannotVote) { try await sync.voteOnCancellation(c.id, keep: true) }
        for m in ["riley", "casey"] {
            _ = try await sync.simulateRemote { try $0.voteOnCancellation(c.id, keep: false, by: m, at: now) }
        }
        after = await sync.snapshot()
        XCTAssertEqual(after.cancellationStatus(after.cancellation(c.id)!, at: now), .overturned)
        XCTAssertFalse(after.summaries.first { $0.key == mine.key }!.isCancelled)
        XCTAssertEqual(Scoring.score(for: "alex", sessions: after.summaries, in: week, at: now), before)
    }

    func testVoteOnTheSeededChallenge() async throws {
        let sync = makeSync()
        try await sync.voteOnCancellation("seed-cancellation-1", keep: true)
        let snap = await sync.snapshot()
        // Riley and Alex keep it: overturn can't reach 3 of 4 any more.
        XCTAssertEqual(snap.cancellationStatus(snap.cancellation("seed-cancellation-1")!, at: now), .stands)
        await expect(.votingClosed) { try await sync.voteOnCancellation("seed-cancellation-1", keep: false) }
        await expect(.alreadyChallenged) { try await sync.challengeCancellation("seed-cancellation-1", reason: nil) }
    }

    func testPublishedPhotoIsPosted() async throws {
        let sync = makeSync()
        let id = try await sync.publishPhoto(Data([1]), metadata: PhotoMetadata(sessionID: "s", classID: "calc2",
                                                                               takenAt: now.addingTimeInterval(-60)))
        let feed = await sync.snapshot().feedItems(at: now, calendar: calendar)
        XCTAssertEqual(feed.first?.kind, .photo(photoID: id, sessionID: "s"))
        XCTAssertEqual(feed.first?.memberID, "alex")
    }

    func testPhotoCaptionIsValidatedAndPosted() async throws {
        let sync = makeSync()
        let taken = now.addingTimeInterval(-60)
        await expect(.invalidCaption(.containsLink)) {
            _ = try await sync.publishPhoto(Data([1]), metadata: PhotoMetadata(sessionID: "s", takenAt: taken,
                                                                             caption: "go to foo.com"))
        }
        await expect(.invalidCaption(.tooManyWords(count: 11, limit: 10))) {
            _ = try await sync.publishPhoto(Data([1]), metadata: PhotoMetadata(sessionID: "s", takenAt: taken,
                                                                             caption: "a b c d e f g h i j k"))
        }
        let stored = await sync.photo(id: "photo-circle-1")
        XCTAssertNil(stored, "nothing stored for a refused caption")
        let id = try await sync.publishPhoto(Data([1]), metadata: PhotoMetadata(sessionID: "s", takenAt: taken,
                                                                               caption: "  front   row 😎 "))
        let feed = await sync.snapshot().feedItems(at: now, calendar: calendar)
        XCTAssertEqual(feed.first?.kind, .photo(photoID: id, sessionID: "s", caption: "front row 😎"))
        let blank = try await sync.publishPhoto(Data([1]), metadata: PhotoMetadata(sessionID: "t", takenAt: taken,
                                                                                  caption: "   "))
        let posted = await sync.snapshot().posts.first { $0.id == FeedItem.photoID(blank) }
        XCTAssertEqual(posted?.kind, .photo(photoID: blank, sessionID: "t", caption: nil))
    }

    func testSnapshotWithSocialIsCodable() async throws {
        let snap = await makeSync().snapshot()
        XCTAssertFalse(snap.posts.isEmpty)
        let decoded = try JSONDecoder().decode(GroupSnapshot.self, from: JSONEncoder().encode(snap))
        XCTAssertEqual(decoded, snap)
    }
}
