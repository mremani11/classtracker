import Foundation
import CryptoKit
import ClassDomain
import ClassSync

/// Social layer (feed posts, reactions, comments, proposals, cancellations) on Firestore.
/// Pure like the rest of `FirestoreLayout`: no Firebase types, unit-tested on the simulator.
///
/// Shapes are chosen so `firebase/firestore.rules` can check that every write is the writer's own:
/// docs a person authors carry their uid as the doc-id prefix and in an author field; things other
/// members add to someone else's doc (a report, an acceptance, a vote) are map entries keyed by the
/// writer's uid, so a rule can check "this update touches only `<map>.<my uid>`".
///
/// Every command first runs through the `GroupSnapshot` reducer (`GroupSnapshot+Social.swift`), and
/// only the objects it returns are written. The `…Update(from:to:)` functions turn "object before,
/// object after" into the smallest update, so a write never touches other people's entries.
extension FirestoreLayout {
    static let feed = "feed"
    static let reactions = "reactions"
    static let comments = "comments"
    static let proposals = "proposals"
    static let cancellations = "cancellations"
    static let signatures = "signatures"

    /// `{memberID}_{uuid}`: proposals, cancellations. The rules check the `{uid}_` prefix.
    static func newDocID(memberID: String) -> String { "\(memberID)_\(UUID().uuidString)" }

    /// `{memberID}_{itemID}`: my one comment on an item. Fixed per (member, item), so the rules can
    /// enforce one comment per person per post (a create on an existing doc is an update, which
    /// they refuse). Item ids are `photo:…`, `cancellation:…`, `agreement:…` or `season:…`, all
    /// slash-free. Comments written before this layout have `{uid}_{uuid}` ids and still load.
    static func commentDocID(memberID: String, itemID: String) -> String {
        "\(memberID)_\(itemID.replacingOccurrences(of: "/", with: "_"))"
    }

    /// `{memberID}_re_{parentCommentID}`: my one reply to a comment.
    static func replyDocID(memberID: String, parentID: String) -> String { "\(memberID)_re_\(parentID)" }

    /// The feed, reactions and comments listeners only read docs dated from here on: **last**
    /// week's Monday 00:00 (local) minus two days. Last week is kept so the weekly recap can rank
    /// its top posts after the feed clears (`Recaps`); the two days let a friend a time zone or two
    /// away see the same weeks. The feed itself still shows this week only (`Feed.isVisible`).
    static let socialWindowSlack: TimeInterval = 2 * 86_400

    static func socialWindowStart(now: Date, calendar: Calendar) -> Date {
        let thisWeek = Feed.visibleWeek(at: now, calendar: calendar)
        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: calendar)
        return min(thisWeek.start, lastWeek.start).addingTimeInterval(-socialWindowSlack)
    }

    // MARK: - signatures/{uid}

    /// One doc per signer, id = their uid, written once by them: `{signedAt, effectiveFrom}`, plus
    /// `strokes` (Bytes, `SignatureStrokes.encoded()`, ≤ 8 000) when they drew a signature (stage 8).
    static func signatureFields(_ s: AgreementSignature) -> [String: Any] {
        var f: [String: Any] = ["signedAt": s.signedAt, "effectiveFrom": s.effectiveFrom, "schemaVersion": schemaVersion]
        if let strokes = s.strokes, !strokes.isEmpty, let data = try? strokes.encoded() { f["strokes"] = data }
        return f
    }

    /// Unreadable strokes are dropped; the signature still counts.
    static func signature(id: String, fields f: [String: Any]) -> AgreementSignature? {
        guard let signedAt = f["signedAt"] as? Date, let from = f["effectiveFrom"] as? Date else { return nil }
        let strokes = (f["strokes"] as? Data).flatMap { try? SignatureStrokes(encoded: $0) }
        return AgreementSignature(memberID: id, signedAt: signedAt, effectiveFrom: from,
                                  strokes: strokes.flatMap { $0.isEmpty ? nil : $0 })
    }

    // MARK: - feed/{photoDocId}  (photo posts; every other feed item is derived, see FeedItem)

    /// The post's doc id is the photo's doc id, so it starts with the author's uid and the rules can
    /// check the photo is theirs. `createdAt` is when the photo was taken (as in `FakeSync`).
    /// The badge is never written at creation (the create rule keeps its old shape): the author sets
    /// it afterwards with an update touching only `badge` and `badgeAt` (`FirebaseSync.setPostBadge`).
    static func postFields(_ item: FeedItem) -> [String: Any]? {
        guard case .photo(let photoID, let sessionID, let caption) = item.kind else { return nil }
        var f: [String: Any] = ["authorId": item.memberID, "type": item.kind.typeName, "photoId": photoID,
                                "createdAt": item.createdAt, "schemaVersion": schemaVersion]
        if let sessionID { f["sessionId"] = sessionID }
        if let caption { f["caption"] = caption }
        if let song = item.song { f[postSongField] = songFields(song) }
        return f
    }

    /// The song on a photo post, written at creation only. The rules (`validSong`) refuse any other field in it.
    static let postSongField = "song"

    static func songFields(_ s: PostSong) -> [String: Any] {
        var f: [String: Any] = ["trackId": s.id, "title": s.title, "artist": s.artist, "url": s.link.absoluteString,
                                "start": s.start, "explicit": s.isExplicit]
        if let preview = s.previewLink { f["previewUrl"] = preview.absoluteString }
        if let artwork = s.artwork { f["artworkUrl"] = artwork.absoluteString }
        return f
    }

    /// Nil when missing or when anything in it breaks a rule (`PostSong`): the post is then shown without a song.
    /// A bad cover only costs the cover.
    static func postSong(_ value: Any?) -> PostSong? {
        guard let f = value as? [String: Any], let id = f["trackId"] as? Int, let title = f["title"] as? String,
              let artist = f["artist"] as? String, let link = f["url"] as? String,
              let start = (f["start"] as? NSNumber)?.doubleValue,
              f["previewUrl"] == nil || f["previewUrl"] is String else { return nil }
        return PostSong(id: id, title: title, artist: artist, link: link, preview: f["previewUrl"] as? String,
                        artwork: f["artworkUrl"] as? String, start: start, isExplicit: (f["explicit"] as? NSNumber)?.boolValue ?? false)
    }

    static func post(id docID: String, fields f: [String: Any]) -> FeedItem? {
        guard let author = f["authorId"] as? String, let type = f["type"] as? String,
              let createdAt = f["createdAt"] as? Date else { return nil }
        switch type {
        case "photo":
            guard let photoID = f["photoId"] as? String else { return nil }
            return FeedItem(id: FeedItem.photoID(photoID), memberID: author, createdAt: createdAt,
                            kind: .photo(photoID: photoID, sessionID: f["sessionId"] as? String,
                                         caption: f["caption"] as? String),
                            badge: postBadge(f[postBadgeField]), badgePosition: badgePosition(f[badgePositionField]),
                            song: postSong(f[postSongField]))
        default:
            // Written by a newer app: kept as `.unknown`, which screens skip.
            return FeedItem(id: "\(type):\(docID)", memberID: author, createdAt: createdAt, kind: .unknown(type: type))
        }
    }

    /// The badge the author shows on their photo post (stage 8): a `BadgeKind` raw value.
    static let postBadgeField = "badge"

    /// Nil when missing, not a string, or a kind this build doesn't know.
    static func postBadge(_ value: Any?) -> BadgeKind? {
        (value as? String).flatMap(BadgeKind.init(rawValue:))
    }

    /// Where the badge sits: `{x, y}`, 0…1 of the photo from its top left. Missing = the default corner.
    static let badgePositionField = "badgeAt"

    static func badgePositionFields(_ p: BadgePosition) -> [String: Any] { ["x": p.x, "y": p.y] }

    /// Nil when missing, not two numbers, or off the photo.
    static func badgePosition(_ value: Any?) -> BadgePosition? {
        guard let f = value as? [String: Any], let x = (f["x"] as? NSNumber)?.doubleValue,
              let y = (f["y"] as? NSNumber)?.doubleValue,
              (0...1).contains(x), (0...1).contains(y) else { return nil }
        return BadgePosition(x: x, y: y)
    }

    /// The feed (and photo) doc of a photo post's item id, `photo:<doc id>`. Nil for any other item.
    static func photoDocID(itemID: String) -> String? {
        let prefix = FeedItem.photoID("")
        guard itemID.hasPrefix(prefix) else { return nil }
        let id = String(itemID.dropFirst(prefix.count))
        return isValidDocID(id) ? id : nil
    }

    // MARK: - reactions/{uid}_{sha256(itemId, emoji)}

    /// One doc per (member, item, emoji), keyed by the member: re-adding overwrites, removing deletes.
    /// Item ids contain `/`-prone parts (class ids) and emoji, so the rest of the id is a hash.
    static func reactionDocID(memberID: String, itemID: String, emoji: String) -> String {
        let digest = SHA256.hash(data: Data("\(itemID)\n\(emoji)".utf8))
        return "\(memberID)_" + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func reactionDocID(_ r: Reaction) -> String {
        reactionDocID(memberID: r.memberID, itemID: r.itemID, emoji: r.emoji)
    }

    static func reactionFields(_ r: Reaction) -> [String: Any] {
        ["itemId": r.itemID, "memberId": r.memberID, "emoji": r.emoji, "createdAt": r.createdAt,
         "schemaVersion": schemaVersion]
    }

    static func reaction(fields f: [String: Any]) -> Reaction? {
        guard let item = f["itemId"] as? String, let member = f["memberId"] as? String,
              let emoji = f["emoji"] as? String, let at = f["createdAt"] as? Date else { return nil }
        return Reaction(itemID: item, memberID: member, emoji: emoji, createdAt: at)
    }

    // MARK: - comments/{uid}_{uuid}

    /// `reports` is a map `{reporterUid: reportedAt}`: any member adds only their own key.
    /// `replyTo` (a reply's parent comment id) is set once, at creation. Editing changes `text` and
    /// `editedAt`; deleting sets `deletedAt` (a tombstone); only the author may do either.
    static func commentFields(_ c: Comment) -> [String: Any] {
        var f: [String: Any] = ["itemId": c.itemID, "authorId": c.authorID, "text": c.text,
                                "createdAt": c.createdAt,
                                "reports": Dictionary(c.reports.map { ($0.memberID, $0.reportedAt as Any) },
                                                      uniquingKeysWith: { a, _ in a }),
                                "schemaVersion": schemaVersion]
        if let r = c.replyToID { f["replyTo"] = r }
        if let d = c.editedAt { f["editedAt"] = d }
        if let d = c.deletedAt { f["deletedAt"] = d }
        return f
    }

    static func comment(id: String, fields f: [String: Any]) -> Comment? {
        guard let item = f["itemId"] as? String, let author = f["authorId"] as? String,
              let text = f["text"] as? String, let at = f["createdAt"] as? Date else { return nil }
        let reports = (f["reports"] as? [String: Any] ?? [:])
            .compactMap { uid, value in (value as? Date).map { CommentReport(memberID: uid, reportedAt: $0) } }
            .sorted { ($0.reportedAt, $0.memberID) < ($1.reportedAt, $1.memberID) }
        return Comment(id: id, itemID: item, authorID: author, text: text, createdAt: at,
                       replyToID: f["replyTo"] as? String, editedAt: f["editedAt"] as? Date,
                       deletedAt: f["deletedAt"] as? Date, reports: reports)
    }

    /// The fields to update (dotted keys are field paths, for `updateData`). Empty: nothing to write.
    static func commentUpdate(from before: Comment, to after: Comment) -> [String: Any] {
        var u: [String: Any] = [:]
        if after.text != before.text || after.editedAt != before.editedAt, let d = after.editedAt {
            u["text"] = after.text
            u["editedAt"] = d
        }
        if after.deletedAt != before.deletedAt, let d = after.deletedAt { u["deletedAt"] = d }
        for r in after.reports where !before.isReported(by: r.memberID) {
            u["reports.\(r.memberID)"] = r.reportedAt
        }
        return u
    }

    // MARK: - proposals/{uid}_{uuid}

    /// `acceptances` is a map `{uid: acceptedAt}`: each member adds only their own key. The proposer
    /// accepts by proposing. `outcome` / `closedAt` / `effectiveFrom` / `declinedBy` change once,
    /// from `open`, written by whoever's command closed it.
    static func proposalFields(_ p: SettingProposal) -> [String: Any] {
        var f: [String: Any] = ["proposerId": p.proposerID, "createdAt": p.createdAt,
                                "acceptances": Dictionary(p.acceptedBy.map { ($0, p.createdAt as Any) },
                                                          uniquingKeysWith: { a, _ in a }),
                                "outcome": p.outcome.rawValue, "schemaVersion": schemaVersion]
        switch p.change {
        case .agreement(let text):
            f["type"] = "agreement"
            f["text"] = text
        case .season(let season):
            f["type"] = "season"
            if let season { f["season"] = seasonFields(season) } else { f["season"] = NSNull() }
        }
        if let d = p.declinedBy { f["declinedBy"] = d }
        if let d = p.closedAt { f["closedAt"] = d }
        if let d = p.effectiveFrom { f["effectiveFrom"] = d }
        return f
    }

    static func proposal(id: String, fields f: [String: Any]) -> SettingProposal? {
        guard let proposer = f["proposerId"] as? String, let createdAt = f["createdAt"] as? Date,
              let type = f["type"] as? String,
              let outcome = SettingProposal.Outcome(rawValue: f["outcome"] as? String ?? "") else { return nil }
        let change: SettingProposal.Change
        switch type {
        case "agreement":
            guard let text = f["text"] as? String else { return nil }
            change = .agreement(text: text)
        case "season":
            if let s = f["season"] as? [String: Any] {
                guard let season = season(fields: s) else { return nil }
                change = .season(season)
            } else {
                change = .season(nil)
            }
        default:
            return nil
        }
        let accepted = (f["acceptances"] as? [String: Any] ?? [:])
            .map { uid, value in (uid, value as? Date ?? createdAt) }
            .sorted { ($0.1, $0.0) < ($1.1, $1.0) }
            .map { $0.0 }
        return SettingProposal(id: id, proposerID: proposer, createdAt: createdAt, change: change,
                               acceptedBy: accepted, outcome: outcome, declinedBy: f["declinedBy"] as? String,
                               closedAt: f["closedAt"] as? Date, effectiveFrom: f["effectiveFrom"] as? Date)
    }

    /// The update for an existing proposal: my acceptance (`acceptances.<uid>`), and the outcome
    /// fields if the command closed it (agreed, declined, superseded).
    static func proposalUpdate(from before: SettingProposal, to after: SettingProposal, at now: Date) -> [String: Any] {
        var u: [String: Any] = [:]
        for uid in after.acceptedBy where !before.acceptedBy.contains(uid) { u["acceptances.\(uid)"] = now }
        if after.outcome != before.outcome {
            u["outcome"] = after.outcome.rawValue
            if let d = after.closedAt { u["closedAt"] = d }
            if let d = after.effectiveFrom { u["effectiveFrom"] = d }
            if let d = after.declinedBy { u["declinedBy"] = d }
        }
        return u
    }

    /// Two members who accept at the same moment as the last two each see the other missing, so
    /// neither closes the proposal. Read such a proposal as agreed at its last acceptance (every
    /// phone computes the same `effectiveFrom`). A proposal is only closed by a write, so once a
    /// member leaves, an already-closed proposal never re-opens.
    ///
    /// Voters follow the bet (`Bet.voters`). Only proposals with two or more voters can race; a
    /// proposal with a single voter is closed by that voter's own write.
    static func settleRacedAcceptances(_ proposals: [SettingProposal], memberIDs: [String],
                                       signatures: [AgreementSignature] = [],
                                       acceptedAt: [String: Date], calendar: Calendar) -> [SettingProposal] {
        proposals.map { p in
            let voters = Bet.voters(for: p.subject, proposerID: p.proposerID, memberIDs: memberIDs,
                                    signatures: signatures)
            guard p.isOpen, voters.count >= 2, Proposals.isAgreed(p, voters: voters) else { return p }
            var out = p
            let at = acceptedAt[p.id] ?? p.createdAt
            out.outcome = .agreed
            out.closedAt = at
            out.effectiveFrom = Proposals.effectiveDate(agreedAt: at, calendar: calendar)
            return out
        }
    }

    /// The latest acceptance time in a proposal doc (for `settleRacedAcceptances`).
    static func lastAcceptance(fields f: [String: Any]) -> Date? {
        (f["acceptances"] as? [String: Any] ?? [:]).values.compactMap { $0 as? Date }.max()
    }

    static func seasonFields(_ s: Season) -> [String: Any] {
        ["id": s.id, "name": s.name, "start": s.start, "end": s.end]
    }

    static func season(fields f: [String: Any]) -> Season? {
        guard let id = f["id"] as? String, let name = f["name"] as? String,
              let start = f["start"] as? Date, let end = f["end"] as? Date else { return nil }
        return Season(id: id, name: name, start: start, end: end)
    }

    // MARK: - cancellations/{uid}_{uuid}

    /// Written by the poster without `challenge` / `votes`. A challenger adds `challenge` plus their
    /// own `votes.<uid>` (to overturn); every other voter writes only `votes.<uid>`.
    static func cancellationFields(_ c: Cancellation) -> [String: Any] {
        var f: [String: Any] = ["posterId": c.posterID, "sessionId": c.sessionID, "classId": c.classID,
                                "classLabel": c.classLabel, "scheduledStart": c.scheduledStart,
                                "scheduledEnd": c.scheduledEnd, "postedAt": c.postedAt,
                                "schemaVersion": schemaVersion]
        if let n = c.note { f["note"] = n }
        if let ch = c.challenge {
            f["challenge"] = challengeFields(ch)
            f["votes"] = Dictionary(ch.votes.map { ($0.memberID, voteFields($0) as Any) },
                                    uniquingKeysWith: { _, b in b })
        }
        return f
    }

    static func challengeFields(_ ch: Cancellation.Challenge) -> [String: Any] {
        var f: [String: Any] = ["challengerId": ch.challengerID, "challengedAt": ch.challengedAt]
        if let r = ch.reason { f["reason"] = r }
        return f
    }

    static func voteFields(_ v: Cancellation.Vote) -> [String: Any] {
        ["keep": v.keepCancellation, "at": v.votedAt]
    }

    static func cancellation(id: String, fields f: [String: Any]) -> Cancellation? {
        guard let poster = f["posterId"] as? String, let session = f["sessionId"] as? String,
              let classID = f["classId"] as? String, let label = f["classLabel"] as? String,
              let start = f["scheduledStart"] as? Date, let end = f["scheduledEnd"] as? Date,
              let posted = f["postedAt"] as? Date else { return nil }
        var challenge: Cancellation.Challenge?
        if let ch = f["challenge"] as? [String: Any], let challenger = ch["challengerId"] as? String,
           let at = ch["challengedAt"] as? Date {
            let votes = (f["votes"] as? [String: Any] ?? [:]).compactMap { uid, value -> Cancellation.Vote? in
                guard let v = value as? [String: Any], let keep = (v["keep"] as? NSNumber)?.boolValue,
                      let votedAt = v["at"] as? Date else { return nil }
                return Cancellation.Vote(memberID: uid, keepCancellation: keep, votedAt: votedAt)
            }.sorted { ($0.votedAt, $0.memberID) < ($1.votedAt, $1.memberID) }
            challenge = .init(challengerID: challenger, challengedAt: at, reason: ch["reason"] as? String, votes: votes)
        }
        return Cancellation(id: id, posterID: poster, sessionID: session, classID: classID, classLabel: label,
                            scheduledStart: start, scheduledEnd: end, postedAt: posted,
                            note: f["note"] as? String, challenge: challenge)
    }

    /// The update for an existing cancellation: the challenge if it is new, and every vote that is
    /// new or changed (in practice only mine).
    static func cancellationUpdate(from before: Cancellation, to after: Cancellation) -> [String: Any] {
        var u: [String: Any] = [:]
        guard let ch = after.challenge else { return u }
        if before.challenge == nil { u["challenge"] = challengeFields(ch) }
        let old = Dictionary((before.challenge?.votes ?? []).map { ($0.memberID, $0) }, uniquingKeysWith: { _, b in b })
        for v in ch.votes where old[v.memberID] != v { u["votes.\(v.memberID)"] = voteFields(v) }
        return u
    }

    // MARK: - members/{uid}

    /// Most pins a member doc carries (the rules allow the same). At 3 new pins a week that is over a
    /// year of pins; the oldest drop off first.
    static let maxPinnedPhotos = 200

    /// `pinnedPhotos` is a list of small maps, newest pin first, replaced whole (only I write my doc).
    static func pinnedPhotosUpdate(_ pins: [PinnedPhoto]) -> [String: Any] {
        ["pinnedPhotos": ProfilePins.normalised(pins).prefix(maxPinnedPhotos).map(pinFields)]
    }

    static func pinFields(_ p: PinnedPhoto) -> [String: Any] {
        ["photoId": p.photoID, "classLabel": p.classLabel, "takenAt": p.takenAt, "pinnedAt": p.pinnedAt]
    }

    /// Bad entries are skipped; a missing field means no pins.
    static func pinnedPhotos(_ value: Any?) -> [PinnedPhoto] {
        guard let list = value as? [Any] else { return [] }
        let pins = list.compactMap { entry -> PinnedPhoto? in
            guard let f = entry as? [String: Any],
                  let photoID = f["photoId"] as? String, isValidDocID(photoID),
                  let takenAt = f["takenAt"] as? Date,
                  let pinnedAt = f["pinnedAt"] as? Date else { return nil }
            return PinnedPhoto(photoID: photoID, classLabel: f["classLabel"] as? String ?? "",
                               takenAt: takenAt, pinnedAt: pinnedAt)
        }
        return ProfilePins.normalised(pins)
    }

    // MARK: - photos/{uid_uuid}

    /// The JPEG inside a photo doc (Firestore Bytes come back as `Data`).
    static func photoJPEG(fields: [String: Any]) -> Data? {
        guard let data = fields["jpeg"] as? Data, !data.isEmpty else { return nil }
        return data
    }

    /// The selfie inside a photo doc (stage 5); nil when it has none (or it is over the cap).
    static func photoSelfie(fields: [String: Any]) -> Data? {
        guard let data = fields[selfieField] as? Data, !data.isEmpty, data.count <= maxSelfieBytes else { return nil }
        return data
    }

    /// Where a photo's selfie is kept in `SharedPhotoCache` (next to the photo).
    static func selfieCacheKey(_ photoID: String) -> String { "\(photoID)_selfie" }

    /// Kept under `selfieCacheKey` for a photo that has none (photos never change), so it's only asked
    /// for once. One byte: never a JPEG.
    static let noSelfie = Data([0])

    /// A string Firestore accepts as one document id: `document(_:)` raises an exception (not a
    /// Swift error) on a slash, so ids that come from other people are checked first.
    static func isValidDocID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 1500 && !id.contains("/") && id != "." && id != ".."
            && !(id.hasPrefix("__") && id.hasSuffix("__"))
    }
}
