import XCTest
@testable import ClassDomain

final class CancellationTests: XCTestCase {
    // Poster: casey. Eligible voters: alex, sam, jordan, riley (4) → overturn needs 3.
    let members = ["alex", "sam", "jordan", "riley", "casey"]
    let classStart = at(2026, 12, 15, 14, 30)
    var postedAt: Date { classStart.adding(minutes: -40) }

    private func posted(note: String? = nil) throws -> Cancellation {
        try Cancellations.post(id: "c1", sessionID: "econ:20261215", classID: "econ", classLabel: "Econ",
                               scheduledStart: classStart, scheduledEnd: classStart.adding(minutes: 75), note: note,
                               by: "casey", memberIDs: members, existing: [], at: postedAt)
    }

    private func challenged(by member: String = "sam", hoursAfterPost: Double = 1) throws -> Cancellation {
        try Cancellations.challenge(try posted(), reason: nil, by: member, memberIDs: members,
                                    at: postedAt.adding(hours: hoursAfterPost))
    }

    func testPostWindow() throws {
        let end = classStart.adding(minutes: 75)
        func post(at t: Date, existing: [Cancellation] = []) throws -> Cancellation {
            try Cancellations.post(id: "x", sessionID: "s", classID: "c", classLabel: "C", scheduledStart: classStart,
                                   scheduledEnd: end, note: nil, by: "casey", memberIDs: members, existing: existing, at: t)
        }
        XCTAssertNoThrow(try post(at: classStart.adding(hours: -7 * 24)))
        XCTAssertNoThrow(try post(at: end.adding(hours: 24)))
        XCTAssertThrowsError(try post(at: classStart.adding(hours: -7 * 24).adding(minutes: -1))) {
            XCTAssertEqual($0 as? SocialError, .cancellationPostWindowClosed)
        }
        XCTAssertThrowsError(try post(at: end.adding(hours: 24).adding(minutes: 1))) {
            XCTAssertEqual($0 as? SocialError, .cancellationPostWindowClosed)
        }
        let first = try post(at: classStart)
        XCTAssertThrowsError(try post(at: classStart, existing: [first])) {
            XCTAssertEqual($0 as? SocialError, .duplicateCancellation("s"))
        }
        XCTAssertThrowsError(try posted(note: "see www.x.com")) {
            XCTAssertEqual($0 as? SocialError, .invalidComment(.containsLink))
        }
        XCTAssertNil(try posted(note: "   ").note)
    }

    func testUnchallengedStandsAfter48h() throws {
        let c = try posted()
        XCTAssertEqual(Cancellations.status(of: c, memberIDs: members, at: postedAt.adding(hours: 47)),
                       .challengeable(challengeDeadline: postedAt.adding(hours: 48)))
        XCTAssertEqual(Cancellations.status(of: c, memberIDs: members, at: postedAt.adding(hours: 48)), .stands)
    }

    func testChallengeRules() throws {
        let c = try posted()
        XCTAssertThrowsError(try Cancellations.challenge(c, reason: nil, by: "casey", memberIDs: members, at: postedAt)) {
            XCTAssertEqual($0 as? SocialError, .cannotChallengeOwnCancellation)
        }
        XCTAssertThrowsError(try Cancellations.challenge(c, reason: nil, by: "sam", memberIDs: members,
                                                         at: postedAt.adding(hours: 48))) {
            XCTAssertEqual($0 as? SocialError, .challengeWindowClosed)
        }
        XCTAssertNoThrow(try Cancellations.challenge(c, reason: nil, by: "sam", memberIDs: members,
                                                     at: postedAt.adding(hours: 48).adding(minutes: -1)))
        let ch = try challenged()
        XCTAssertEqual(ch.challenge?.votes.map(\.keepCancellation), [false], "challenge = a vote to overturn")
        XCTAssertThrowsError(try Cancellations.challenge(ch, reason: nil, by: "riley", memberIDs: members, at: postedAt)) {
            XCTAssertEqual($0 as? SocialError, .alreadyChallenged)
        }
        XCTAssertThrowsError(try Cancellations.vote(on: c, keepCancellation: true, by: "sam", memberIDs: members, at: postedAt)) {
            XCTAssertEqual($0 as? SocialError, .notChallenged)
        }
    }

    func testStrictMajorityOfEligibleVotersOverturns() throws {
        var c = try challenged()
        let t = postedAt.adding(hours: 2)
        c = try Cancellations.vote(on: c, keepCancellation: false, by: "alex", memberIDs: members, at: t)
        guard case .voting(let tally) = Cancellations.status(of: c, memberIDs: members, at: t) else { return XCTFail() }
        XCTAssertEqual(tally.eligible, 4)
        XCTAssertEqual(tally.overturn, 2)
        XCTAssertEqual(tally.overturnNeeded, 3)
        c = try Cancellations.vote(on: c, keepCancellation: false, by: "jordan", memberIDs: members, at: t)
        XCTAssertEqual(Cancellations.status(of: c, memberIDs: members, at: t), .overturned)
        XCTAssertFalse(Cancellations.status(of: c, memberIDs: members, at: t).excludesSession)
        XCTAssertThrowsError(try Cancellations.vote(on: c, keepCancellation: true, by: "riley", memberIDs: members, at: t)) {
            XCTAssertEqual($0 as? SocialError, .votingClosed)
        }
    }

    func testTieKeepsTheCancellation() throws {
        var c = try challenged()
        let t = postedAt.adding(hours: 2)
        c = try Cancellations.vote(on: c, keepCancellation: false, by: "alex", memberIDs: members, at: t)
        c = try Cancellations.vote(on: c, keepCancellation: true, by: "riley", memberIDs: members, at: t)
        c = try Cancellations.vote(on: c, keepCancellation: true, by: "jordan", memberIDs: members, at: t)
        // 2–2: overturn can no longer reach 3 → settled, kept.
        XCTAssertEqual(Cancellations.status(of: c, memberIDs: members, at: t), .stands)
        XCTAssertThrowsError(try Cancellations.vote(on: c, keepCancellation: false, by: "jordan", memberIDs: members, at: t)) {
            XCTAssertEqual($0 as? SocialError, .votingClosed)
        }
    }

    func testAbstentionsKeepItWhenTimeRunsOut() throws {
        var c = try challenged()
        c = try Cancellations.vote(on: c, keepCancellation: false, by: "alex", memberIDs: members, at: postedAt.adding(hours: 3))
        let deadline = c.challenge!.challengedAt.adding(hours: 48)
        guard case .voting = Cancellations.status(of: c, memberIDs: members, at: deadline.adding(minutes: -1)) else {
            return XCTFail("2 of 4 to overturn, still open")
        }
        XCTAssertEqual(Cancellations.status(of: c, memberIDs: members, at: deadline), .stands)
        XCTAssertThrowsError(try Cancellations.vote(on: c, keepCancellation: false, by: "jordan", memberIDs: members, at: deadline)) {
            XCTAssertEqual($0 as? SocialError, .votingClosed)
        }
    }

    func testVotesAfterTheDeadlineAndFromStrangersAreIgnored() throws {
        var c = try challenged()
        let deadline = c.challenge!.challengedAt.adding(hours: 48)
        // A tampered record: votes written after the deadline, by the poster and by a non-member.
        c.challenge!.votes += [
            .init(memberID: "alex", keepCancellation: false, votedAt: deadline),
            .init(memberID: "jordan", keepCancellation: false, votedAt: deadline.adding(hours: 1)),
            .init(memberID: "casey", keepCancellation: true, votedAt: postedAt.adding(hours: 2)),
            .init(memberID: "mallory", keepCancellation: false, votedAt: postedAt.adding(hours: 2)),
        ]
        let tally = Cancellations.tally(of: c, memberIDs: members)!
        XCTAssertEqual(tally.overturn, 1)
        XCTAssertEqual(tally.keep, 0)
        XCTAssertEqual(Cancellations.status(of: c, memberIDs: members, at: deadline), .stands)
    }

    func testVoterCanChangeTheirVoteAndPosterCannotVote() throws {
        var c = try challenged()
        let t = postedAt.adding(hours: 2)
        c = try Cancellations.vote(on: c, keepCancellation: true, by: "sam", memberIDs: members, at: t)
        XCTAssertEqual(c.challenge?.votes.count, 1)
        XCTAssertEqual(Cancellations.tally(of: c, memberIDs: members)?.keep, 1)
        XCTAssertThrowsError(try Cancellations.vote(on: c, keepCancellation: true, by: "casey", memberIDs: members, at: t)) {
            XCTAssertEqual($0 as? SocialError, .posterCannotVote)
        }
    }

    func testSmallGroups() {
        // Two members: one eligible voter; the challenge alone overturns.
        XCTAssertTrue(VoteTally(eligible: 1, keep: 0, overturn: 1, deadline: later).isOverturned)
        // Three eligible: 2 overturns; 2 keeps settle it.
        XCTAssertTrue(VoteTally(eligible: 3, keep: 0, overturn: 2, deadline: later).isOverturned)
        XCTAssertTrue(VoteTally(eligible: 3, keep: 2, overturn: 1, deadline: later).isKeptForSure)
        XCTAssertFalse(VoteTally(eligible: 3, keep: 1, overturn: 1, deadline: later).isDecided)
    }

    func testApplyToScoring() throws {
        let mine = session(classStart, minutes: 75, present: 0, status: .missed, member: "casey", classID: "econ")
        var c = try posted()
        c.sessionID = mine.id
        let other = session(classStart, minutes: 75, present: 0, status: .missed, member: "sam", classID: "econ")
        let interval = DateInterval(start: at(2026, 12, 14), end: at(2026, 12, 21))

        let applied = Cancellations.apply([c], to: [mine, other], memberIDs: members)
        XCTAssertTrue(applied[0].isCancelled)
        XCTAssertFalse(applied[1].isCancelled, "only the poster's own session")
        XCTAssertEqual(Scoring.score(for: "casey", sessions: applied, in: interval, at: later).countedCount, 0)
        XCTAssertEqual(Cancellations.apply([c], to: applied, memberIDs: members), applied, "idempotent")

        // Overturned: the session counts again, even if the phone had flagged it cancelled.
        var o = try Cancellations.challenge(c, reason: nil, by: "sam", memberIDs: members, at: postedAt)
        for m in ["alex", "jordan"] {
            o = try Cancellations.vote(on: o, keepCancellation: false, by: m, memberIDs: members, at: postedAt)
        }
        let back = Cancellations.apply([o], to: applied, memberIDs: members)
        XCTAssertFalse(back[0].isCancelled)
        XCTAssertEqual(Scoring.score(for: "casey", sessions: back, in: interval, at: later).countedCount, 1)
    }
}
