import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

final class SocialPresentationTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    /// Thursday 17 Dec 2026, 16:00 New York.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }

    // MARK: Comments

    func testCommentDraftCountsWordsLikeTheDomainAndRefusesElevenWords() {
        var draft = CommentDraft()
        XCTAssertFalse(draft.canSend)
        XCTAssertNil(draft.inlineMessage, "no nagging on an empty field")
        XCTAssertEqual(draft.counterText, "0/10")

        draft.text = "front row again 🔥🔥🔥"
        XCTAssertEqual(draft.wordCount, 3, "emoji don't count")
        XCTAssertTrue(draft.canSend)
        XCTAssertNil(draft.inlineMessage)

        draft.text = "one two three four five six seven eight nine ten eleven"
        XCTAssertEqual(draft.wordCount, 11)
        XCTAssertTrue(draft.isOverLimit)
        XCTAssertFalse(draft.canSend)
        XCTAssertEqual(draft.inlineMessage, CommentValidationError.tooManyWords(count: 11, limit: 10).message)
        XCTAssertEqual(draft.counterText, "11/10")

        draft.text = "see bit.ly/x"
        XCTAssertFalse(draft.canSend)
        XCTAssertEqual(draft.inlineMessage, CommentValidationError.containsLink.message)
    }

    // MARK: Reactions

    func testReactionChipsHighlightMineAndTapToggles() {
        let counts = [ReactionCount(emoji: "🔥", memberIDs: ["sam", "alex"]), ReactionCount(emoji: "😂", memberIDs: ["riley"])]
        let chips = ReactionBarModel.chips(counts, me: "alex")
        XCTAssertEqual(chips, [ReactionChip(emoji: "🔥", count: 2, isMine: true),
                               ReactionChip(emoji: "😂", count: 1, isMine: false)])
        XCTAssertTrue(ReactionBarModel.tapRemoves("🔥", counts: counts, me: "alex"))
        XCTAssertFalse(ReactionBarModel.tapRemoves("😂", counts: counts, me: "alex"))
        XCTAssertFalse(ReactionBarModel.tapRemoves("👀", counts: counts, me: "alex"))
        XCTAssertEqual(ReactionBarModel.who(counts[0], names: ["sam": "Sam", "alex": "Alex"]), "Sam, Alex")
        for emoji in ReactionBarModel.quick {
            XCTAssertEqual(try Reactions.validate(emoji: emoji), emoji, "quick row emoji pass the domain rule")
        }
    }

    // MARK: Time and copy

    func testTimeLeft() {
        XCTAssertEqual(TimeLeft.text(until: now.addingTimeInterval(30), now: now), "closing now")
        XCTAssertEqual(TimeLeft.text(until: now.addingTimeInterval(12 * 60 + 5), now: now), "12 min left")
        XCTAssertEqual(TimeLeft.text(until: now.addingTimeInterval(5 * 3600), now: now), "5 h left")
        XCTAssertEqual(TimeLeft.text(until: now.addingTimeInterval(5 * 3600 + 10 * 60), now: now), "5 h 10 min left")
        XCTAssertEqual(TimeLeft.text(until: now.addingTimeInterval(51 * 3600), now: now), "2 d 3 h left")
        XCTAssertEqual(TimeLeft.text(until: now.addingTimeInterval(48 * 3600), now: now), "2 d left")
    }

    func testFeedCopyIsStablePerItem() {
        XCTAssertEqual(StableHash.value("abc"), StableHash.value("abc"))
        XCTAssertNotEqual(StableHash.value("abc"), StableHash.value("abd"))
        let quip = FeedCopy.missedQuip(itemID: "missed:casey|span-casey:20261214")
        XCTAssertEqual(quip, FeedCopy.missedQuip(itemID: "missed:casey|span-casey:20261214"))
        XCTAssertTrue(FeedCopy.missedQuips.contains(quip))
        XCTAssertEqual(FeedCopy.lostStreakTitle(name: "Sam", classLabel: "Calc II", length: 7),
                       "Sam's 7-class streak in Calc II is over")
    }

    // MARK: Cancellations

    private func cancellation(postedAt: Date, challenge: Cancellation.Challenge? = nil) -> Cancellation {
        Cancellation(id: "c1", posterID: "casey", sessionID: "s1", classID: "span", classLabel: "Spanish 201",
                     scheduledStart: postedAt.addingTimeInterval(3600), scheduledEnd: postedAt.addingTimeInterval(7200),
                     postedAt: postedAt, challenge: challenge)
    }

    private let members = ["alex", "sam", "jordan", "riley", "casey"]
    private let names = ["alex": "Alex", "sam": "Sam", "jordan": "Jordan", "riley": "Riley", "casey": "Casey"]

    func testUnchallengedCancellationOffersAChallengeToOthersOnly() {
        let c = cancellation(postedAt: now.addingTimeInterval(-3600))
        let status = Cancellations.status(of: c, memberIDs: members, at: now)
        let other = CancellationPresentation(c, status: status, me: "alex", memberIDs: members, names: names, now: now)
        XCTAssertEqual(other.tone, .open)
        XCTAssertEqual(other.actions, [.challenge])
        XCTAssertTrue(other.statusDetail.contains("1 d 23 h left"), other.statusDetail)
        let poster = CancellationPresentation(c, status: status, me: "casey", memberIDs: members, names: names, now: now)
        XCTAssertEqual(poster.actions, [])
        XCTAssertTrue(poster.isMine)
    }

    func testVotingShowsTallyMyVoteAndBothButtons() throws {
        var c = cancellation(postedAt: now.addingTimeInterval(-3600))
        c = try Cancellations.challenge(c, reason: nil, by: "sam", memberIDs: members, at: now.addingTimeInterval(-1800))
        c = try Cancellations.vote(on: c, keepCancellation: true, by: "alex", memberIDs: members, at: now.addingTimeInterval(-60))
        let status = Cancellations.status(of: c, memberIDs: members, at: now)
        let p = CancellationPresentation(c, status: status, me: "alex", memberIDs: members, names: names, now: now)
        XCTAssertEqual(p.tone, .voting)
        XCTAssertEqual(p.actions, [.voteKeep, .voteOverturn])
        XCTAssertEqual(p.myVote, true)
        XCTAssertEqual(p.tally?.overturn, 1)
        XCTAssertEqual(p.tally?.keep, 1)
        XCTAssertEqual(p.tally?.overturnNeeded, 3)
        XCTAssertTrue(p.statusTitle.contains("Sam"))
    }

    func testOverturnedAndStandingOutcomes() throws {
        var c = cancellation(postedAt: now.addingTimeInterval(-3600))
        c = try Cancellations.challenge(c, reason: "saw the prof", by: "sam", memberIDs: members, at: now.addingTimeInterval(-1800))
        for voter in ["alex", "riley"] {
            c = try Cancellations.vote(on: c, keepCancellation: false, by: voter, memberIDs: members, at: now.addingTimeInterval(-60))
        }
        let overturned = CancellationPresentation(c, status: Cancellations.status(of: c, memberIDs: members, at: now),
                                                  me: "jordan", memberIDs: members, names: names, now: now)
        XCTAssertEqual(overturned.tone, .overturned)
        XCTAssertEqual(overturned.actions, [])

        let late = cancellation(postedAt: now.addingTimeInterval(-49 * 3600))
        let stands = CancellationPresentation(late, status: Cancellations.status(of: late, memberIDs: members, at: now),
                                              me: "alex", memberIDs: members, names: names, now: now)
        XCTAssertEqual(stands.tone, .stands)
        XCTAssertEqual(stands.actions, [])
    }

    func testCancellationCandidatesRespectTheWindowAndSkipPosted() {
        func request(_ id: String, startsIn hours: Double) -> CancellationRequest {
            let start = now.addingTimeInterval(hours * 3600)
            return CancellationRequest(sessionID: id, classID: "x", classLabel: id, scheduledStart: start,
                                       scheduledEnd: start.addingTimeInterval(3600))
        }
        let requests = [request("tomorrow", startsIn: 20), request("past-ok", startsIn: -10),
                        request("too-old", startsIn: -30), request("too-far", startsIn: 8 * 24),
                        request("posted", startsIn: -2), request("tomorrow", startsIn: 20)]
        let posted = Cancellation(id: "c", posterID: "alex", sessionID: "posted", classID: "x", classLabel: "posted",
                                  scheduledStart: now, scheduledEnd: now, postedAt: now)
        let eligible = CancellationCandidates.eligible(sessions: requests, existing: [posted], memberID: "alex", now: now)
        XCTAssertEqual(eligible.map(\.sessionID), ["past-ok", "tomorrow"])

        let summaries = [
            SessionSummary(id: "a", memberID: "alex", classID: "x", classLabel: "X", scheduledStart: now,
                           scheduledEnd: now, minutesPresent: 0, status: .missed),
            SessionSummary(id: "t", memberID: "alex", classID: "x", classLabel: "X", scheduledStart: now,
                           scheduledEnd: now, minutesPresent: 0, status: .missed, isTest: true),
        ]
        XCTAssertEqual(CancellationCandidates.requests(from: summaries).map(\.sessionID), ["a"])
    }

    // MARK: Proposals

    func testProposalPresentationForWaitingMember() {
        let p = SettingProposal(id: "p", proposerID: "riley", createdAt: now.addingTimeInterval(-3600),
                                change: .agreement(text: "Loser buys coffee"), acceptedBy: ["riley", "sam", "gone"])
        let view = ProposalPresentation(p, memberIDs: members, names: names, me: "alex", now: now, calendar: calendar)
        XCTAssertEqual(view.proposerName, "Riley")
        XCTAssertEqual(view.acceptedNames, ["Riley", "Sam"], "people who left are ignored")
        XCTAssertEqual(view.waitingNames, ["Alex", "Jordan", "Casey"])
        XCTAssertTrue(view.canAccept)
        XCTAssertTrue(view.canDecline)
        XCTAssertEqual(view.declineLabel, "Decline")
        // Week lock: agreed on Thursday → effective the next Monday 00:00.
        XCTAssertEqual(view.effectiveIfAgreedNow, calendar.date(from: DateComponents(year: 2026, month: 12, day: 21))!)

        let mine = ProposalPresentation(p, memberIDs: members, names: names, me: "riley", now: now, calendar: calendar)
        XCTAssertFalse(mine.canAccept)
        XCTAssertTrue(mine.iAccepted)
        XCTAssertEqual(mine.declineLabel, "Withdraw")
    }

    func testProposalPresentationOnlyCountsPeopleInTheBet() {
        let p = SettingProposal(id: "p", proposerID: "riley", createdAt: now.addingTimeInterval(-3600),
                                change: .agreement(text: "Loser buys coffee"), acceptedBy: ["riley"])
        let voters = ["riley", "sam", "casey"]
        let outsider = ProposalPresentation(p, memberIDs: members, voters: voters, names: names, me: "alex",
                                            now: now, calendar: calendar)
        XCTAssertEqual(outsider.voterIDs, voters)
        XCTAssertEqual(outsider.waitingNames, ["Sam", "Casey"], "non-signers aren't waited on")
        XCTAssertFalse(outsider.canAccept)
        XCTAssertFalse(outsider.canDecline)
        XCTAssertTrue(outsider.mustSignToVote)

        let signer = ProposalPresentation(p, memberIDs: members, voters: voters, names: names, me: "sam",
                                          now: now, calendar: calendar)
        XCTAssertTrue(signer.canAccept)
        XCTAssertTrue(signer.canDecline)
        XCTAssertFalse(signer.mustSignToVote)
    }

    func testAgreementCopyForTheBet() {
        XCTAssertEqual(AgreementCopy.myBetStatus(signature: nil, now: now),
                       "You're not in the bet. You still show on the board.")
        let monday = Proposals.effectiveDate(agreedAt: now, calendar: calendar)
        let pending = AgreementSignature(memberID: "alex", signedAt: now, effectiveFrom: monday)
        XCTAssertTrue(AgreementCopy.myBetStatus(signature: pending, now: now).hasPrefix("You're in from "))
        XCTAssertEqual(AgreementCopy.myBetStatus(signature: pending, now: monday), "You're in the bet.")
        XCTAssertTrue(AgreementCopy.lockedUntil(now: now, calendar: calendar).hasPrefix("Locked until "))
    }

    // MARK: Gap framing

    func testGapHeadlines() {
        XCTAssertEqual(GapCopy.headline(rank: 2, aboveName: "Jo", classesBehind: 1, minutesBehind: nil, countedThisWeek: 3),
                       "1 class behind Jo")
        XCTAssertEqual(GapCopy.headline(rank: 3, aboveName: "Jo", classesBehind: 2, minutesBehind: nil, countedThisWeek: 3),
                       "2 classes behind Jo")
        XCTAssertEqual(GapCopy.headline(rank: 2, aboveName: "Jo", classesBehind: 0, minutesBehind: 25, countedThisWeek: 3),
                       "Level with Jo on % · 25 min behind")
        XCTAssertEqual(GapCopy.headline(rank: 2, aboveName: "Jo", classesBehind: nil, minutesBehind: nil, countedThisWeek: 3),
                       "Jo hasn't missed a class yet")
        XCTAssertEqual(GapCopy.headline(rank: 1, aboveName: nil, classesBehind: nil, minutesBehind: nil, countedThisWeek: 3),
                       "You're on top. Stay there.")
        XCTAssertEqual(GapCopy.headline(rank: 1, aboveName: nil, classesBehind: nil, minutesBehind: nil, countedThisWeek: 0),
                       "Nobody has a class counted yet.")
    }

    func testGapLineEndsSundayNight() {
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        XCTAssertEqual(GapCopy.endText(week.end, timeZone: calendar.timeZone), "Sun 11:59 pm")
        XCTAssertEqual(GapCopy.line(headline: "1 class behind Jo", classesLeft: 3, weekEnd: week.end,
                                    timeZone: calendar.timeZone),
                       "1 class behind Jo · 3 left this week · ends Sun 11:59 pm")
        XCTAssertEqual(GapCopy.line(headline: "Level with Jo", classesLeft: 1, weekEnd: week.end, timeZone: calendar.timeZone),
                       "Level with Jo · 1 left this week · ends Sun 11:59 pm")
        XCTAssertEqual(GapCopy.line(headline: "Level with Jo", classesLeft: 0, weekEnd: week.end, timeZone: calendar.timeZone),
                       "Level with Jo · no classes left this week · ends Sun 11:59 pm")
    }

    // MARK: Recaps

    func testRecapTakeoverShowsOncePerWeek() {
        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: calendar)
        XCTAssertTrue(RecapGate.shouldShowTakeover(lastWeekStart: lastWeek.start, seenWeekStart: nil, hasActivity: true))
        XCTAssertFalse(RecapGate.shouldShowTakeover(lastWeekStart: lastWeek.start, seenWeekStart: lastWeek.start,
                                                    hasActivity: true), "already seen")
        XCTAssertTrue(RecapGate.shouldShowTakeover(lastWeekStart: lastWeek.start,
                                                   seenWeekStart: lastWeek.start.addingTimeInterval(-7 * 86_400),
                                                   hasActivity: true), "a new week closed")
        XCTAssertFalse(RecapGate.shouldShowTakeover(lastWeekStart: lastWeek.start, seenWeekStart: nil, hasActivity: false),
                       "nothing happened, nothing to celebrate")
    }

    func testSeededRecapCopy() throws {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: calendar)
        let recap = try XCTUnwrap(seed.snapshot.recap(.week, containing: lastWeek.start, season: seed.season,
                                                      terms: seed.terms, at: now, calendar: calendar))
        let names = Dictionary(seed.members.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        XCTAssertFalse(RecapCopy.crownLine(recap, names: names).isEmpty)
        XCTAssertTrue(RecapCopy.title(recap).hasPrefix("Week of "))
        XCTAssertEqual(RecapCopy.quip(recap), RecapCopy.quip(recap), "stable on every phone")
        XCTAssertEqual(RecapCopy.names(["a", "b", "c"], ["a": "A", "b": "B", "c": "C"]), "A, B and C")
        XCTAssertEqual(RecapCopy.percent(66.6), "67%")
        XCTAssertEqual(RecapCopy.percent(nil), "–")
    }

    func testBadgeCopyCoversEveryKind() {
        for kind in BadgeKind.allCases {
            XCTAssertFalse(BadgeCopy.title(kind).isEmpty)
            XCTAssertFalse(BadgeCopy.symbol(kind).isEmpty)
            XCTAssertFalse(BadgeCopy.blurb(kind).isEmpty)
        }
        XCTAssertTrue(BadgeKind.sleepInSpecialist.isTeasing)
        XCTAssertFalse(BadgeKind.eightAMWarrior.isTeasing)
    }

    func testAgreementDraft() {
        var draft = AgreementDraft(text: "Same", original: "Same")
        XCTAssertNil(draft.error)
        XCTAssertFalse(draft.canPropose, "nothing changed")
        draft.text = "   "
        XCTAssertEqual(draft.error, AgreementTextError.empty.message)
        draft.text = String(repeating: "a", count: Proposals.maxAgreementCharacters + 1)
        XCTAssertNotNil(draft.error)
        XCTAssertFalse(draft.canPropose)
        draft.text = "Lowest % buys pizza"
        XCTAssertTrue(draft.canPropose)
    }

    // MARK: Home overlay and season

    func testSeasonHasOneSourceOfTruth() {
        let group = Season(id: "g", name: "Group", start: now, end: now.addingTimeInterval(86_400))
        let saved = Season(id: "s", name: "Saved", start: now, end: now.addingTimeInterval(86_400))
        let sample = Season(id: "x", name: "Sample", start: now, end: now.addingTimeInterval(86_400))
        XCTAssertEqual(HomeSocialOverlay.season(groupSeason: group, inGroup: true, saved: saved, sample: sample).season, group)
        let inGroupNoSeason = HomeSocialOverlay.season(groupSeason: nil, inGroup: true, saved: saved, sample: sample)
        XCTAssertEqual(inGroupNoSeason.season, sample, "the phone's saved season is ignored in a circle")
        XCTAssertTrue(inGroupNoSeason.isSample)
        XCTAssertNil(HomeSocialOverlay.season(groupSeason: nil, inGroup: true, saved: saved, sample: nil).season)
        let alone = HomeSocialOverlay.season(groupSeason: group, inGroup: false, saved: saved, sample: sample)
        XCTAssertEqual(alone.season, saved)
        XCTAssertFalse(alone.isSample)
    }

    func testOverlayAppliesCancellationsAndOptOutFlagsToHome() throws {
        let seed = SeedData.generate(now: now, calendar: calendar)
        var snap = seed.snapshot
        _ = try snap.setMissedClassPostsOptOut(true, for: "alex")
        let overlay = HomeSocialOverlay(snapshot: snap, at: now)
        XCTAssertEqual(overlay.optedOut, ["alex", "jordan"])

        let members = overlay.members(seed.members.map { Member(id: $0.id, displayName: $0.displayName) })
        XCTAssertEqual(Set(members.filter(\.optedOutOfMissedPosts).map(\.id)), ["alex", "jordan"])

        // A raw summary for the seeded cancellation comes out cancelled.
        let c = try XCTUnwrap(snap.cancellations.first)
        var raw = try XCTUnwrap(seed.summaries.first { $0.key == c.sessionKey })
        raw.isCancelled = false
        XCTAssertTrue(overlay.summaries([raw])[0].isCancelled)

        // The leaderboard rows carry the flag.
        let stats = HomeStats.compute(me: members[0], members: members, summaries: seed.summaries, terms: seed.terms,
                                      now: now, calendar: calendar)
        XCTAssertEqual(Set(stats.weekly.filter(\.optedOutOfMissedPosts).map(\.memberID)), ["alex", "jordan"])

        // Home re-runs only when what it shows changes.
        let key = HomeSocialOverlay.Key(snap)
        var reacted = snap
        let item = snap.feedItems(at: now, calendar: calendar)[0].id
        _ = try reacted.react("🦄", to: item, by: "alex", at: now, calendar: calendar)
        XCTAssertEqual(HomeSocialOverlay.Key(reacted), key)
        _ = try reacted.setMissedClassPostsOptOut(false, for: "alex")
        XCTAssertNotEqual(HomeSocialOverlay.Key(reacted), key)
    }

    // MARK: Errors and pins

    func testErrorMessagesAreUserFacing() {
        XCTAssertEqual(SocialErrorText.message(for: SocialError.challengeWindowClosed),
                       SocialError.challengeWindowClosed.message)
        XCTAssertEqual(SocialErrorText.message(for: SocialError.invalidComment(.containsLink)), "No links in comments.")
        XCTAssertEqual(SocialErrorText.message(for: SyncError.emptyPhoto), "The photo was empty. Take it again.")
        XCTAssertFalse(SocialErrorText.message(for: URLError(.notConnectedToInternet)).isEmpty)
    }

    func testOnlySharedPinnedPhotosReachTheProfile() {
        func record(_ id: String, pinned: Bool, shared: String?) -> PhotoRecord {
            PhotoRecord(id: id, occurrenceID: "o", classID: "c", className: "Bio", takenAt: now, pinned: pinned,
                        pinnedAt: pinned ? now : nil, archiveBytes: 1, shareBytes: 1, sharedPhotoID: shared)
        }
        let pins = PinSync.pins(from: [record("a", pinned: true, shared: "photo-a"),
                                       record("b", pinned: true, shared: nil),
                                       record("c", pinned: false, shared: "photo-c")])
        XCTAssertEqual(pins, [PinnedPhoto(photoID: "photo-a", classLabel: "Bio", takenAt: now, pinnedAt: now)])
    }
}
