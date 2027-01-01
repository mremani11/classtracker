import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// A tiny stand-in for Firestore's document semantics: `setData` replaces a doc, `updateData` with a
/// dotted key sets one map entry (`reports.uidA`), `delete` removes it. Lets the tests replay what
/// `FirebaseSync` writes and decode it the way its listeners do.
private struct DocStore {
    private(set) var docs: [String: [String: Any]] = [:]

    mutating func set(_ collection: String, _ id: String, _ fields: [String: Any]) {
        docs["\(collection)/\(id)"] = fields
    }

    mutating func update(_ collection: String, _ id: String, _ fields: [String: Any]) {
        var doc = docs["\(collection)/\(id)"] ?? [:]
        for (key, value) in fields {
            let parts = key.split(separator: ".", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                var map = doc[parts[0]] as? [String: Any] ?? [:]
                map[parts[1]] = value
                doc[parts[0]] = map
            } else {
                doc[key] = value
            }
        }
        docs["\(collection)/\(id)"] = doc
    }

    mutating func delete(_ collection: String, _ id: String) { docs["\(collection)/\(id)"] = nil }

    func list(_ collection: String) -> [(id: String, fields: [String: Any])] {
        docs.filter { $0.key.hasPrefix(collection + "/") }
            .map { (id: String($0.key.dropFirst(collection.count + 1)), fields: $0.value) }
            .sorted { $0.id < $1.id }
    }
}

final class SocialSyncLayoutTests: XCTestCase {
    /// Wednesday 14 Jan 2026, 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_768_392_000)
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let alex = Member(id: "uidA", displayName: "Alex")
    private let sam = Member(id: "uidB", displayName: "Sam")

    private func at(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }

    private func emptySnapshot() -> GroupSnapshot {
        FirestoreLayout.snapshot(groupID: "g1", groupFields: ["name": "Flat 4", "agreement": "Loser buys pizza"],
                                 members: [alex, sam], summaries: [], calendar: calendar)
    }

    // MARK: - Mapping round trips

    func testPhotoPostRoundTrip() throws {
        let post = FeedItem(id: FeedItem.photoID("uidA_p1"), memberID: "uidA", createdAt: at(-3600),
                            kind: .photo(photoID: "uidA_p1", sessionID: "bio:20260114"))
        let f = try XCTUnwrap(FirestoreLayout.postFields(post))
        XCTAssertEqual(f["authorId"] as? String, "uidA")
        XCTAssertEqual(f["type"] as? String, "photo")
        XCTAssertEqual(FirestoreLayout.post(id: "uidA_p1", fields: f), post)

        let noSession = FeedItem(id: FeedItem.photoID("uidA_p2"), memberID: "uidA", createdAt: now,
                                 kind: .photo(photoID: "uidA_p2", sessionID: nil))
        XCTAssertEqual(FirestoreLayout.post(id: "uidA_p2", fields: try XCTUnwrap(FirestoreLayout.postFields(noSession))),
                       noSession)
        XCTAssertNil(try XCTUnwrap(FirestoreLayout.postFields(noSession))["caption"], "no caption, no field")

        let captioned = FeedItem(id: FeedItem.photoID("uidA_p3"), memberID: "uidA", createdAt: now,
                                 kind: .photo(photoID: "uidA_p3", sessionID: "bio:20260114", caption: "front row 😎"))
        let cf = try XCTUnwrap(FirestoreLayout.postFields(captioned))
        XCTAssertEqual(cf["caption"] as? String, "front row 😎")
        XCTAssertEqual(FirestoreLayout.post(id: "uidA_p3", fields: cf), captioned)
    }

    func testAPostsSongRoundTripsAndABadOneOnlyCostsTheSong() throws {
        func song(preview: String?) throws -> PostSong {
            try XCTUnwrap(PostSong(id: 1_440_861_221, title: "Front Row", artist: "The Early Birds", link: "https://music.apple.com/us/album/1?i=2",
                                   preview: preview, artwork: "https://is1-ssl.mzstatic.com/a/150x150bb.jpg", start: 7.5, isExplicit: true))
        }
        var post = FeedItem(id: FeedItem.photoID("uidA_p1"), memberID: "uidA", createdAt: now,
                            kind: .photo(photoID: "uidA_p1", sessionID: nil, caption: "hi"))
        XCTAssertNil(FirestoreLayout.postFields(post)?["song"], "no song, no field")
        for preview in ["https://audio-ssl.itunes.apple.com/a.m4a", nil] {
            post.song = try song(preview: preview)
            XCTAssertEqual(FirestoreLayout.post(id: "uidA_p1", fields: try XCTUnwrap(FirestoreLayout.postFields(post))), post)
        }
        post.song = try song(preview: "https://audio-ssl.itunes.apple.com/a.m4a")
        let fields = try XCTUnwrap(FirestoreLayout.postFields(post)), good = try XCTUnwrap(fields["song"] as? [String: Any])
        XCTAssertEqual(Set(good.keys), ["trackId", "title", "artist", "url", "previewUrl", "artworkUrl", "start", "explicit"], "what the rules allow")
        post.song = nil
        let changes: [(String, Any?)] = [("url", "https://evil.com/a"), ("previewUrl", "https://evil.com/a.m4a"), ("previewUrl", 5),
                                         ("start", 99.0), ("start", "1"), ("title", nil), ("trackId", "x")]
        var bad: [Any] = ["a song", 5, [String: Any]()]
        for (key, value) in changes {
            var f = good
            f[key] = value
            bad.append(f)
        }
        for value in bad {
            var f = fields
            f["song"] = value
            XCTAssertEqual(FirestoreLayout.post(id: "uidA_p1", fields: f), post, "\(value)")
        }
        for cover in ["https://evil.com/a.jpg", 5] as [Any] {
            var f = fields, s = good
            s["artworkUrl"] = cover
            f["song"] = s
            let read = FirestoreLayout.post(id: "uidA_p1", fields: f)?.song
            XCTAssertEqual(read?.title, "Front Row", "a bad cover only costs the cover")
            XCTAssertNil(read?.artwork)
        }
    }

    func testOnlyPhotoPostsAreStoredAndUnknownTypesSurvive() {
        let derived = FeedItem(id: FeedItem.cancellationID("c1"), memberID: "uidA", createdAt: now,
                               kind: .cancellation(cancellationID: "c1"))
        XCTAssertNil(FirestoreLayout.postFields(derived))
        let future = FirestoreLayout.post(id: "uidA_x", fields: ["authorId": "uidA", "type": "poll", "createdAt": now])
        XCTAssertEqual(future?.kind, .unknown(type: "poll"))
        XCTAssertNil(FirestoreLayout.post(id: "uidA_x", fields: ["authorId": "uidA", "type": "photo", "createdAt": now]))
    }

    func testReactionRoundTripAndDocID() {
        let r = Reaction(itemID: "missed:uidB|bio/1:20260113", memberID: "uidA", emoji: "🔥", createdAt: now)
        XCTAssertEqual(FirestoreLayout.reaction(fields: FirestoreLayout.reactionFields(r)), r)

        let id = FirestoreLayout.reactionDocID(r)
        XCTAssertTrue(id.hasPrefix("uidA_"))
        XCTAssertFalse(id.contains("/"))
        XCTAssertEqual(id.count, "uidA_".count + 64)
        XCTAssertEqual(id, FirestoreLayout.reactionDocID(memberID: "uidA", itemID: r.itemID, emoji: "🔥"))
        XCTAssertNotEqual(id, FirestoreLayout.reactionDocID(memberID: "uidA", itemID: r.itemID, emoji: "👍"))
        XCTAssertNotEqual(id, FirestoreLayout.reactionDocID(memberID: "uidB", itemID: r.itemID, emoji: "🔥"))
    }

    func testCommentRoundTripAndUpdates() {
        let c = Comment(id: "uidB_c1", itemID: "photo:uidA_p1", authorID: "uidB", text: "nice one", createdAt: now)
        XCTAssertEqual(FirestoreLayout.comment(id: c.id, fields: FirestoreLayout.commentFields(c)), c)

        var reported = c
        reported.reports = [CommentReport(memberID: "uidA", reportedAt: at(60))]
        XCTAssertEqual(FirestoreLayout.comment(id: c.id, fields: FirestoreLayout.commentFields(reported)), reported)
        let reportUpdate = FirestoreLayout.commentUpdate(from: c, to: reported)
        XCTAssertEqual(Set(reportUpdate.keys), ["reports.uidA"])
        XCTAssertEqual(reportUpdate["reports.uidA"] as? Date, at(60))
        XCTAssertTrue(FirestoreLayout.commentUpdate(from: reported, to: reported).isEmpty)

        var deleted = c
        deleted.deletedAt = at(120)
        XCTAssertEqual(FirestoreLayout.comment(id: c.id, fields: FirestoreLayout.commentFields(deleted)), deleted)
        XCTAssertEqual(Set(FirestoreLayout.commentUpdate(from: c, to: deleted).keys), ["deletedAt"])

        var edited = c
        edited.text = "nicer one"
        edited.editedAt = at(90)
        XCTAssertEqual(FirestoreLayout.comment(id: c.id, fields: FirestoreLayout.commentFields(edited)), edited)
        let editUpdate = FirestoreLayout.commentUpdate(from: c, to: edited)
        XCTAssertEqual(Set(editUpdate.keys), ["text", "editedAt"])
        XCTAssertEqual(editUpdate["text"] as? String, "nicer one")

        let reply = Comment(id: "uidA_re_uidB_c1", itemID: "photo:uidA_p1", authorID: "uidA", text: "ty",
                            createdAt: at(30), replyToID: "uidB_c1")
        let rf = FirestoreLayout.commentFields(reply)
        XCTAssertEqual(rf["replyTo"] as? String, "uidB_c1")
        XCTAssertNil(FirestoreLayout.commentFields(c)["replyTo"], "a top-level comment has no replyTo field")
        XCTAssertEqual(FirestoreLayout.comment(id: reply.id, fields: rf), reply)
    }

    func testCommentDocIDsMakeOnePerPersonPerPost() {
        // The rules check exactly these shapes: `{uid}_{itemId}` and `{uid}_re_{parentId}`.
        XCTAssertEqual(FirestoreLayout.commentDocID(memberID: "uidB", itemID: "photo:uidA_p1"), "uidB_photo:uidA_p1")
        XCTAssertEqual(FirestoreLayout.commentDocID(memberID: "uidB", itemID: "cancellation:uidC_x"),
                       "uidB_cancellation:uidC_x")
        XCTAssertEqual(FirestoreLayout.replyDocID(memberID: "uidA", parentID: "uidB_photo:uidA_p1"),
                       "uidA_re_uidB_photo:uidA_p1")
        XCTAssertTrue(FirestoreLayout.isValidDocID(FirestoreLayout.commentDocID(memberID: "uidB", itemID: "photo:uidA_p1")))
        XCTAssertFalse(FirestoreLayout.commentDocID(memberID: "u", itemID: "a/b").contains("/"))
    }

    func testProposalRoundTripEveryChange() {
        let season = Season(id: "s1", name: "Spring", start: at(0), end: at(90 * 86_400))
        for change in [SettingProposal.Change.agreement(text: "Loser buys pizza"), .season(season), .season(nil)] {
            let p = SettingProposal(id: "uidA_p", proposerID: "uidA", createdAt: now, change: change, acceptedBy: ["uidA"])
            let f = FirestoreLayout.proposalFields(p)
            XCTAssertEqual(FirestoreLayout.proposal(id: p.id, fields: f), p, "\(change)")
            XCTAssertEqual(FirestoreLayout.lastAcceptance(fields: f), now)
        }
        let noSeason = FirestoreLayout.proposalFields(
            SettingProposal(id: "x", proposerID: "uidA", createdAt: now, change: .season(nil), acceptedBy: ["uidA"]))
        XCTAssertTrue(noSeason["season"] is NSNull)
    }

    func testAnAgreedProposalNeedsItsAcceptancesOnceEverythingHasLoaded() {
        // Thursday 14 January 2027.
        let closed = Date(timeIntervalSince1970: 1_799_928_000), long = closed.addingTimeInterval(-20 * 86_400)
        let members = ["uidA", "uidB"].map { Member(id: $0, displayName: $0, joinedAt: long) }
        let signed = members.map { AgreementSignature(memberID: $0.id, signedAt: long, effectiveFrom: long.addingTimeInterval(7 * 86_400)) }
        func snapshot(_ accepted: [String], loaded: SnapshotParts = .all, knowsMembers: Bool = true) -> GroupSnapshot {
            let p = SettingProposal(id: "p", proposerID: "uidA", createdAt: closed, change: .agreement(text: "New bet"), acceptedBy: accepted,
                                    outcome: .agreed, closedAt: closed, effectiveFrom: Proposals.effectiveDate(agreedAt: closed, calendar: calendar))
            return FirestoreLayout.snapshot(groupID: "g1", groupFields: ["name": "Flat 4", "agreement": "Loser buys pizza"], members: members,
                                            summaries: [], proposals: [p], signatures: signed, loaded: loaded, knowsMembers: knowsMembers,
                                            calendar: calendar)
        }
        let later = closed.addingTimeInterval(14 * 86_400)
        XCTAssertEqual(snapshot(["uidA", "uidB"]).settings(at: later).agreement.text, "New bet")
        XCTAssertEqual(snapshot(["uidA"]).settings(at: later).agreement.text, "Loser buys pizza")
        // Not judged before it can be.
        XCTAssertEqual(snapshot(["uidA"], knowsMembers: false).proposals.first?.outcome, .agreed)
        XCTAssertEqual(snapshot(["uidA"], loaded: SnapshotParts.all.subtracting(.bet)).proposals.first?.outcome, .agreed)
    }

    func testRacedAcceptancesStayAgreedWheneverTheySigned() {
        // Thursday 14 January 2027. Nobody closed it: who is in the bet now decides (`settleRacedAcceptances`).
        let closed = Date(timeIntervalSince1970: 1_799_928_000), long = closed.addingTimeInterval(-20 * 86_400)
        let members = ["uidA", "uidB", "uidC"].map { Member(id: $0, displayName: $0, joinedAt: long) }
        let hour: TimeInterval = 3600
        for change in [SettingProposal.Change.agreement(text: "New bet"), .season(nil)] {
            let raced = SettingProposal(id: "p", proposerID: "uidA", createdAt: closed.addingTimeInterval(-hour), change: change,
                                        acceptedBy: ["uidA", "uidB"])
            for a in [-48 * hour, -2 * hour, 48 * hour] {
                for b in [-48 * hour, -2 * hour, 48 * hour] {
                    let signed = [("uidA", a), ("uidB", b)].map { id, t in
                        AgreementSignature(memberID: id, signedAt: closed.addingTimeInterval(t),
                                           effectiveFrom: closed.addingTimeInterval(t + 7 * 86_400))
                    }
                    let snap = FirestoreLayout.snapshot(groupID: "g1", groupFields: ["name": "Flat 4"], members: members, summaries: [],
                                                        proposals: [raced], proposalAcceptedAt: ["p": closed], signatures: signed,
                                                        calendar: calendar)
                    XCTAssertEqual(snap.proposals.first?.outcome, .agreed, "\(change.subject) \(a) \(b)")
                    XCTAssertEqual(snap.proposals.first?.closedAt, closed)
                }
            }
        }
    }

    func testProposalUpdatesTouchOnlyMyAcceptanceAndTheOutcome() {
        let open = SettingProposal(id: "uidA_p", proposerID: "uidA", createdAt: now,
                                   change: .agreement(text: "Pizza"), acceptedBy: ["uidA"])
        var agreed = open
        agreed.acceptedBy.append("uidB")
        agreed.outcome = .agreed
        agreed.closedAt = at(60)
        agreed.effectiveFrom = at(5 * 86_400)
        let u = FirestoreLayout.proposalUpdate(from: open, to: agreed, at: at(60))
        XCTAssertEqual(Set(u.keys), ["acceptances.uidB", "outcome", "closedAt", "effectiveFrom"])
        XCTAssertEqual(u["outcome"] as? String, "agreed")

        var declined = open
        declined.outcome = .declined
        declined.declinedBy = "uidB"
        declined.closedAt = at(60)
        XCTAssertEqual(Set(FirestoreLayout.proposalUpdate(from: open, to: declined, at: at(60)).keys),
                       ["outcome", "closedAt", "declinedBy"])

        var superseded = open
        superseded.outcome = .superseded
        superseded.closedAt = at(60)
        XCTAssertEqual(Set(FirestoreLayout.proposalUpdate(from: open, to: superseded, at: at(60)).keys),
                       ["outcome", "closedAt"])
        XCTAssertTrue(FirestoreLayout.proposalUpdate(from: open, to: open, at: at(60)).isEmpty)
    }

    func testRacedLastAcceptancesSettleAsAgreed() {
        // Both accepted at once: neither phone saw the other, so neither closed it.
        let raced = SettingProposal(id: "p", proposerID: "uidA", createdAt: now, change: .season(nil),
                                    acceptedBy: ["uidA", "uidB"])
        let settled = FirestoreLayout.settleRacedAcceptances([raced], memberIDs: ["uidA", "uidB"],
                                                             acceptedAt: ["p": at(60)], calendar: calendar)
        XCTAssertEqual(settled[0].outcome, .agreed)
        XCTAssertEqual(settled[0].closedAt, at(60))
        // Agreed on a Wednesday: effective the next Monday 00:00 (19 Jan 2026).
        XCTAssertEqual(settled[0].effectiveFrom, Date(timeIntervalSince1970: 1_768_780_800))

        let waiting = FirestoreLayout.settleRacedAcceptances([raced], memberIDs: ["uidA", "uidB", "uidC"],
                                                             acceptedAt: ["p": at(60)], calendar: calendar)
        XCTAssertEqual(waiting[0], raced)

        // With a bet, the voters are the signers: uidC hasn't signed, so A and B are enough.
        let signatures = ["uidA", "uidB"].map {
            AgreementSignature(memberID: $0, signedAt: at(-86_400 * 30), effectiveFrom: at(-86_400 * 25))
        }
        let inBet = FirestoreLayout.settleRacedAcceptances([raced], memberIDs: ["uidA", "uidB", "uidC"],
                                                           signatures: signatures, acceptedAt: ["p": at(60)],
                                                           calendar: calendar)
        XCTAssertEqual(inBet[0].outcome, .agreed)
    }

    func testSignatureRoundTrip() {
        let s = AgreementSignature(memberID: "uidA", signedAt: now, effectiveFrom: at(5 * 86_400))
        let f = FirestoreLayout.signatureFields(s)
        XCTAssertEqual(Set(f.keys), ["signedAt", "effectiveFrom", "schemaVersion"])
        XCTAssertEqual(FirestoreLayout.signature(id: "uidA", fields: f), s)
        XCTAssertNil(FirestoreLayout.signature(id: "uidA", fields: ["signedAt": now]))
    }

    func testCancellationRoundTripAndUpdates() {
        let posted = Cancellation(id: "uidA_c", posterID: "uidA", sessionID: "bio:20260115", classID: "bio",
                                  classLabel: "Bio 101", scheduledStart: at(86_400), scheduledEnd: at(89_400),
                                  postedAt: now, note: "prof emailed")
        let f = FirestoreLayout.cancellationFields(posted)
        XCTAssertNil(f["challenge"])
        XCTAssertNil(f["votes"])
        XCTAssertEqual(FirestoreLayout.cancellation(id: posted.id, fields: f), posted)

        var challenged = posted
        challenged.challenge = .init(challengerID: "uidB", challengedAt: at(60), reason: "saw the prof",
                                     votes: [.init(memberID: "uidB", keepCancellation: false, votedAt: at(60))])
        XCTAssertEqual(FirestoreLayout.cancellation(id: posted.id, fields: FirestoreLayout.cancellationFields(challenged)),
                       challenged)
        XCTAssertEqual(Set(FirestoreLayout.cancellationUpdate(from: posted, to: challenged).keys),
                       ["challenge", "votes.uidB"])

        var voted = challenged
        voted.challenge!.votes.append(.init(memberID: "uidC", keepCancellation: true, votedAt: at(120)))
        let voteUpdate = FirestoreLayout.cancellationUpdate(from: challenged, to: voted)
        XCTAssertEqual(Set(voteUpdate.keys), ["votes.uidC"])
        XCTAssertEqual((voteUpdate["votes.uidC"] as? [String: Any])?["keep"] as? Bool, true)
        XCTAssertEqual(FirestoreLayout.cancellation(id: posted.id, fields: FirestoreLayout.cancellationFields(voted)), voted)
    }

    func testMemberWithTheRetiredOptOutFieldStillDecodes() {
        let old = FirestoreLayout.member(id: "u", fields: ["displayName": "Sam", "optedOutOfMissedPosts": true])
        XCTAssertEqual(old, Member(id: "u", displayName: "Sam"))
        XCTAssertEqual(FirestoreLayout.member(id: "u", fields: ["displayName": "Sam"]), Member(id: "u", displayName: "Sam"))
    }

    func testSocialWindowStartsBeforeLastMonday() {
        // Last week's Monday (5 Jan 2026 00:00 UTC) minus two days: last week's posts stay for the recap.
        XCTAssertEqual(FirestoreLayout.socialWindowStart(now: now, calendar: calendar),
                       Date(timeIntervalSince1970: 1_768_176_000 - 7 * 86_400 - 2 * 86_400))
    }

    // MARK: - Reducer → writes → decode, as two phones would see it

    /// Runs commands through the shared reducer, writes only what it returns (in FirebaseSync's
    /// shapes), and checks that decoding the stored docs gives back exactly the reducer's state.
    func testReducerWritesDecodeToTheSameSnapshot() throws {
        var snap = emptySnapshot()
        var store = DocStore()
        typealias L = FirestoreLayout

        let post = FeedItem(id: FeedItem.photoID("uidA_p1"), memberID: "uidA", createdAt: at(-3600),
                            kind: .photo(photoID: "uidA_p1", sessionID: nil))
        try snap.addPost(post)
        store.set(L.feed, "uidA_p1", try XCTUnwrap(L.postFields(post)))

        let fire = try XCTUnwrap(try snap.react("🔥", to: post.id, by: "uidB", at: now, calendar: calendar))
        store.set(L.reactions, L.reactionDocID(fire), L.reactionFields(fire))
        let thumbs = try XCTUnwrap(try snap.react("👍", to: post.id, by: "uidB", at: at(10), calendar: calendar))
        store.set(L.reactions, L.reactionDocID(thumbs), L.reactionFields(thumbs))
        XCTAssertNil(try snap.react("🔥", to: post.id, by: "uidB", at: at(20), calendar: calendar)) // no-op: no write
        let removed = try XCTUnwrap(try snap.unreact("👍", from: post.id, by: "uidB", at: at(30)))
        store.delete(L.reactions, L.reactionDocID(removed))

        let comment = try snap.comment(id: "uidB_c1", text: "nice one", on: post.id, by: "uidB", at: now,
                                       calendar: calendar)
        store.set(L.comments, comment.id, L.commentFields(comment))
        let reported = try snap.reportComment(comment.id, by: "uidA", at: at(60))
        store.update(L.comments, comment.id, L.commentUpdate(from: comment, to: reported))
        let mine = try snap.comment(id: "uidA_c2", text: "thanks", on: post.id, by: "uidA", at: at(90),
                                    calendar: calendar)
        store.set(L.comments, mine.id, L.commentFields(mine))
        let gone = try snap.deleteComment(mine.id, by: "uidA", at: at(100))
        store.update(L.comments, mine.id, L.commentUpdate(from: mine, to: gone))
        // The photographer (uidA) replies to uidB's comment; uidB edits theirs.
        let reply = try snap.reply(id: L.replyDocID(memberID: "uidA", parentID: comment.id), text: "ty 😎",
                                   to: comment.id, by: "uidA", at: at(110), calendar: calendar)
        store.set(L.comments, reply.id, L.commentFields(reply))
        let beforeEdit = try XCTUnwrap(snap.comment(comment.id))
        let edited = try snap.editComment(comment.id, text: "very nice one", by: "uidB", at: at(115))
        store.update(L.comments, comment.id, L.commentUpdate(from: beforeEdit, to: edited))

        // Nobody in the bet yet: the first Agreement is agreed at once and its proposer signs it.
        let first = try snap.propose(id: "uidA_p1", change: .agreement(text: "Loser buys coffee"), by: "uidA",
                                     at: now, calendar: calendar)
        XCTAssertEqual(first[0].outcome, .agreed)
        store.set(L.proposals, first[0].id, L.proposalFields(first[0]))
        let signature = try XCTUnwrap(snap.signature("uidA"))
        store.set(L.signatures, "uidA", L.signatureFields(signature))
        // A change now needs uidA, the one person in the bet; uidB proposing doesn't count.
        let second = try snap.propose(id: "uidB_p2", change: .agreement(text: "Loser buys pizza"), by: "uidB",
                                      at: at(30), calendar: calendar)
        XCTAssertEqual(second.map(\.id), ["uidB_p2"])
        XCTAssertTrue(second[0].isOpen)
        store.set(L.proposals, second[0].id, L.proposalFields(second[0]))
        let beforeAccept = try XCTUnwrap(snap.proposal("uidB_p2"))
        let agreed = try snap.acceptProposal("uidB_p2", by: "uidA", at: at(120), calendar: calendar)
        XCTAssertEqual(agreed.outcome, .agreed)
        store.update(L.proposals, agreed.id, L.proposalUpdate(from: beforeAccept, to: agreed, at: at(120)))

        let request = CancellationRequest(sessionID: "bio:20260115", classID: "bio", classLabel: "Bio 101",
                                          scheduledStart: at(86_400), scheduledEnd: at(89_400))
        let cancelled = try snap.postCancellation(id: "uidA_x", request, by: "uidA", at: now)
        store.set(L.cancellations, cancelled.id, L.cancellationFields(cancelled))
        let challenged = try snap.challengeCancellation(cancelled.id, reason: "saw the prof", by: "uidB", at: at(180))
        store.update(L.cancellations, cancelled.id, L.cancellationUpdate(from: cancelled, to: challenged))

        var acceptedAt: [String: Date] = [:]
        let proposals = store.list(L.proposals).compactMap { d -> SettingProposal? in
            acceptedAt[d.id] = L.lastAcceptance(fields: d.fields)
            return L.proposal(id: d.id, fields: d.fields)
        }
        let rebuilt = L.snapshot(
            groupID: "g1", groupFields: ["name": "Flat 4", "agreement": "Loser buys pizza"], members: [sam, alex],
            summaries: [],
            posts: store.list(L.feed).compactMap { L.post(id: $0.id, fields: $0.fields) },
            reactions: store.list(L.reactions).compactMap { L.reaction(fields: $0.fields) },
            comments: store.list(L.comments).compactMap { L.comment(id: $0.id, fields: $0.fields) },
            proposals: proposals, proposalAcceptedAt: acceptedAt,
            cancellations: store.list(L.cancellations).compactMap { L.cancellation(id: $0.id, fields: $0.fields) },
            signatures: store.list(L.signatures).compactMap { L.signature(id: $0.id, fields: $0.fields) },
            calendar: calendar)

        XCTAssertEqual(rebuilt.posts, snap.posts)
        XCTAssertEqual(rebuilt.reactions, [fire])
        XCTAssertEqual(rebuilt.comments.sorted { $0.id < $1.id }, snap.comments.sorted { $0.id < $1.id })
        XCTAssertEqual(rebuilt.proposals, snap.proposals.sorted { $0.createdAt < $1.createdAt })
        XCTAssertEqual(rebuilt.cancellations, snap.cancellations)
        XCTAssertEqual(rebuilt.signatures, snap.signatures)
        XCTAssertEqual(rebuilt.settings(at: at(7 * 86_400)).agreement.text, "Loser buys pizza")
        let row = rebuilt.feed(at: at(200), calendar: calendar).first { $0.id == post.id }
        XCTAssertEqual(row?.comments.map(\.text), ["very nice one"])
        XCTAssertEqual(row?.threads.first?.reply?.text, "ty 😎")
        XCTAssertEqual(row?.reactions.map(\.emoji), ["🔥"])
    }

    // MARK: - Assembler and hub

    func testAssemblerWaitsForEveryListener() {
        let a = SnapshotAssembler(groupID: "g1", calendar: calendar)
        XCTAssertNil(a.update(groupFields: ["name": "Flat 4"]))
        XCTAssertNil(a.update(members: [alex]))
        XCTAssertNil(a.update(summaries: []))
        XCTAssertNil(a.update(posts: []))
        XCTAssertNil(a.update(reactions: []))
        XCTAssertNil(a.update(comments: []))
        XCTAssertNil(a.update(proposals: []))
        let snap = a.update(cancellations: [])
        XCTAssertEqual(snap?.members, [alex])
        XCTAssertNotNil(a.update(summaries: []))
    }

    func testSnapshotAppliesCancellationsAndDropsLeaversPosts() {
        let session = SessionSummary(id: "bio:20260115", memberID: "uidA", classID: "bio", classLabel: "Bio 101",
                                     scheduledStart: at(86_400), scheduledEnd: at(89_400), minutesPresent: 0,
                                     status: .missed)
        let c = Cancellation(id: "uidA_x", posterID: "uidA", sessionID: session.id, classID: "bio",
                             classLabel: "Bio 101", scheduledStart: at(86_400), scheduledEnd: at(89_400), postedAt: now)
        let leaverPost = FeedItem(id: FeedItem.photoID("gone_p"), memberID: "gone", createdAt: now,
                                  kind: .photo(photoID: "gone_p", sessionID: nil))
        let snap = FirestoreLayout.snapshot(groupID: "g1", groupFields: [:], members: [alex, sam],
                                            summaries: [session], posts: [leaverPost], cancellations: [c],
                                            calendar: calendar)
        XCTAssertEqual(snap.summaries.first?.isCancelled, true)
        XCTAssertTrue(snap.posts.isEmpty)
    }

    func testHubRunsCommandsOnTheLatestSnapshot() async throws {
        let hub = SnapshotHub()
        XCTAssertThrowsError(try hub.apply { _ in () }) { XCTAssertEqual($0 as? SnapshotHubError, .notSyncedYet) }
        let none = await hub.firstSnapshot(timeout: 0)
        XCTAssertNil(none)

        hub.receive(emptySnapshot())
        var iterator = hub.subscribe().makeAsyncIterator()
        let first = await iterator.next()
        XCTAssertEqual(first?.members.count, 2)

        let calendar = self.calendar, now = self.now
        let c = try hub.apply { try $0.proposeAgreement(by: "uidA", at: now, calendar: calendar) }
        XCTAssertEqual(c.proposerID, "uidA")
        let second = await iterator.next()
        XCTAssertEqual(second?.proposals.count, 1)

        // A failing command changes nothing.
        XCTAssertThrowsError(try hub.apply { try $0.acceptProposal("nope", by: "uidA", at: now, calendar: calendar) })
        XCTAssertEqual(hub.current?.proposals.count, 1)

        XCTAssertEqual(hub.observerCount, 1)
        hub.stop()
        let ended = await iterator.next()
        XCTAssertNil(ended)
    }

    /// The real Firebase SDK, offline: the social docs survive Firestore's own types (nested
    /// Timestamps in maps, null, dotted-path updates on map entries).
    func testSocialRoundTripThroughOfflineFirestore() async throws {
        let post = FeedItem(id: FeedItem.photoID("uidA_p1"), memberID: "uidA", createdAt: at(-3600),
                            kind: .photo(photoID: "uidA_p1", sessionID: "bio:20260114"))
        let reaction = Reaction(itemID: post.id, memberID: "uidB", emoji: "🔥", createdAt: now)
        let comment = Comment(id: "uidB_c1", itemID: post.id, authorID: "uidB", text: "nice one", createdAt: now)
        var reported = comment
        reported.reports = [CommentReport(memberID: "uidA", reportedAt: at(60))]
        let proposal = SettingProposal(id: "uidA_p", proposerID: "uidA", createdAt: now, change: .season(nil),
                                       acceptedBy: ["uidA"])
        var agreed = proposal
        agreed.acceptedBy.append("uidB")
        agreed.outcome = .agreed
        agreed.closedAt = at(120)
        agreed.effectiveFrom = Date(timeIntervalSince1970: 1_768_780_800)
        let posted = Cancellation(id: "uidA_x", posterID: "uidA", sessionID: "bio:20260115", classID: "bio",
                                  classLabel: "Bio 101", scheduledStart: at(86_400), scheduledEnd: at(89_400),
                                  postedAt: now)
        var challenged = posted
        challenged.challenge = .init(challengerID: "uidB", challengedAt: at(180), reason: nil,
                                     votes: [.init(memberID: "uidB", keepCancellation: false, votedAt: at(180))])

        let result = try await FirestoreSelfTest.socialRoundTrip(
            post: post, reaction: reaction, comment: (comment, reported), proposal: (proposal, agreed, at(120)),
            cancellation: (posted, challenged))
        XCTAssertEqual(result.post, post)
        XCTAssertEqual(result.reaction, reaction)
        XCTAssertEqual(result.comment, reported)
        XCTAssertEqual(result.proposal, agreed)
        XCTAssertEqual(result.proposalAcceptedAt, at(120))
        XCTAssertEqual(result.cancellation, challenged)
    }
}

private extension GroupSnapshot {
    mutating func proposeAgreement(by memberID: String, at now: Date, calendar: Calendar) throws -> SettingProposal {
        try propose(id: "\(memberID)_p", change: .agreement(text: "Loser buys pizza"), by: memberID, at: now,
                    calendar: calendar)[0]
    }
}
