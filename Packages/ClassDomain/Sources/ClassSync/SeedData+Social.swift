import Foundation
import ClassDomain

/// The seeded social layer for the current week: captioned photo posts with reactions and
/// comments (one deleted, one reported, one edited, author replies), a forced miss that the
/// board shows but the feed doesn't, a pending Agreement proposal, an agreed season change
/// waiting for Monday, and a challenged cancellation with votes in progress. Deterministic:
/// derived from `now` and the seeded sessions only, no randomness. Every object passes the
/// same rules the live commands enforce (tests check that).
extension SeedData {
    struct Social {
        var posts: [FeedItem] = []
        var reactions: [Reaction] = []
        var comments: [Comment] = []
        var cancellations: [Cancellation] = []
        var proposals: [SettingProposal] = []
    }

    /// One-line captions for seeded photo posts (each passes `Captions.validate`).
    static let photoCaptions = ["front row, as always 😎", "8am and still smiling ☕", nil,
                                "quiz today, pray for me 🙏", "the prof brought donuts 🍩"]

    static let agreementProposalText =
        "Lowest weekly % buys everyone coffee on Monday. Season loser hosts dinner and does the dishes."

    /// Adds the social seed, adjusting `summaries` (a forced miss, photos, a cancelled flag).
    static func social(summaries: inout [SessionSummary], now: Date, calendar: Calendar,
                       firstPhotoNumber: Int) -> Social {
        var out = Social()
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        func clamp(_ d: Date) -> Date { min(now, max(week.start, d)) }
        func hoursAgo(_ h: Double) -> Date { clamp(now.addingTimeInterval(-h * 3600)) }
        func between(_ a: Date, _ b: Date, _ f: Double) -> Date { a.addingTimeInterval(b.timeIntervalSince(a) * f) }
        func thisWeek(_ s: SessionSummary) -> Bool {
            week.start <= s.scheduledStart && s.scheduledEnd <= now && !s.isTest && !s.isCancelled
        }

        // 1. Casey says a class was cancelled; Sam challenged it, Riley voted to keep it.
        //    Eligible voters: alex, sam, jordan, riley → overturn needs 3, keep is settled at 2.
        //    So the vote stays open, and the current member (Alex) can still vote.
        let caseyClasses = profiles.first { $0.member.id == "casey" }!.classIDs
        var candidates: [(def: ClassDef, start: Date, end: Date)] = []
        var day = calendar.startOfDay(for: now.addingTimeInterval(-20 * 3600))
        let lastDay = now.addingTimeInterval(6 * 86_400)
        while day <= lastDay {
            let weekday = calendar.component(.weekday, from: day)
            for def in classes where !def.isTest && caseyClasses.contains(def.id) && def.weekdays.contains(weekday) {
                guard let start = calendar.date(byAdding: .minute, value: def.startMinute, to: day),
                      let end = calendar.date(byAdding: .minute, value: def.endMinute, to: day),
                      start >= now.addingTimeInterval(-20 * 3600), start <= lastDay else { continue }
                candidates.append((def, start, end))
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        candidates.sort { $0.start < $1.start }
        let target = candidates.last { $0.end <= now } ?? candidates.first
        var cancelledSessionID: String?
        if let t = target {
            let sessionID = "\(t.def.id)-casey:\(dayKey(t.start, calendar))"
            cancelledSessionID = sessionID
            let postedAt = t.end <= now ? clamp(t.start.addingTimeInterval(-40 * 60)) : hoursAgo(3)
            let challengedAt = between(postedAt, now, 0.5)
            out.cancellations.append(Cancellation(
                id: "seed-cancellation-1", posterID: "casey", sessionID: sessionID, classID: t.def.id,
                classLabel: t.def.label, scheduledStart: t.start, scheduledEnd: t.end, postedAt: postedAt,
                note: "Prof emailed, \(t.def.label) is off today 🙌",
                challenge: .init(challengerID: "sam", challengedAt: challengedAt, reason: "Saw the prof in the hall 👀",
                                 votes: [.init(memberID: "sam", keepCancellation: false, votedAt: challengedAt),
                                         .init(memberID: "riley", keepCancellation: true,
                                               votedAt: between(challengedAt, now, 0.5))])))
            if let i = summaries.firstIndex(where: { $0.memberID == "casey" && $0.id == sessionID }) {
                summaries[i].isCancelled = true
            }
        }

        // 2. Casey missed their first class of the week: the board shows it, the feed doesn't.
        if let i = summaries.firstIndex(where: { $0.memberID == "casey" && thisWeek($0) && $0.id != cancelledSessionID }) {
            summaries[i].status = .missed
            summaries[i].minutesPresent = min(12, max(0, summaries[i].scheduledMinutes / 2 - 1))
            summaries[i].photoID = nil
            summaries[i].resolutionNote = nil
        }

        // 3. Photos: Alex, Riley and Sam each have one this week (assigned to their latest
        //    verified session when the random history gave them none). Every photo this week
        //    is posted to the feed.
        var photoNumber = firstPhotoNumber
        for memberID in ["alex", "riley", "sam"] {
            let mine = summaries.indices.filter { summaries[$0].memberID == memberID && thisWeek(summaries[$0]) }
            guard !mine.contains(where: { summaries[$0].photoID != nil }),
                  let i = mine.last(where: { summaries[$0].status == .verified }) else { continue }
            summaries[i].photoID = "seed-photo-\(photoNumber)"
            photoNumber += 1
        }
        out.posts = summaries.filter { thisWeek($0) && $0.photoID != nil }
            .sorted { ($0.scheduledStart, $0.memberID, $0.id) < ($1.scheduledStart, $1.memberID, $1.id) }
            .enumerated().map { n, s in
                FeedItem(id: FeedItem.photoID(s.photoID!), memberID: s.memberID,
                         createdAt: s.scheduledStart.addingTimeInterval(17 * 60),
                         kind: .photo(photoID: s.photoID!, sessionID: s.id,
                                      caption: photoCaptions[n % photoCaptions.count]),
                         song: n % 2 == 0 ? FakeSongSearch.seeded(n / 2) : nil)
            }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }

        // 4. Proposals: a season change everyone agreed (effective next Monday), and an open
        //    Agreement change still waiting on Alex and Jordan.
        let seasonAgreedAt = hoursAgo(28)
        let seasonEnd = calendar.date(byAdding: .day, value: 16 * 7, to: week.end)!
        out.proposals = [
            SettingProposal(id: "seed-proposal-season", proposerID: "sam", createdAt: hoursAgo(52),
                            change: .season(Season(id: "second-semester", name: "Second semester",
                                                   start: week.end, end: seasonEnd)),
                            acceptedBy: ["sam", "alex", "riley", "casey", "jordan"], outcome: .agreed,
                            closedAt: seasonAgreedAt,
                            effectiveFrom: Proposals.effectiveDate(agreedAt: seasonAgreedAt, calendar: calendar)),
            SettingProposal(id: "seed-proposal-agreement", proposerID: "riley", createdAt: hoursAgo(30),
                            change: .agreement(text: agreementProposalText),
                            acceptedBy: ["riley", "sam", "casey"]),
        ]

        // 5. Reactions and comments.
        var commentNumber = 1
        func react(_ itemID: String, _ createdAt: Date, _ pairs: [(String, String)]) {
            for (k, (member, emoji)) in pairs.enumerated() {
                out.reactions.append(Reaction(itemID: itemID, memberID: member, emoji: emoji,
                                              createdAt: between(createdAt, now, 0.1 + 0.1 * Double(k))))
            }
        }
        /// One comment per author per item; `replyTo` makes it the post author's reply.
        @discardableResult
        func comment(_ itemID: String, _ createdAt: Date, _ f: Double, _ author: String, _ text: String,
                     replyTo: String? = nil, edited: Bool = false, deleted: Bool = false,
                     reportedBy: [String] = []) -> String {
            let at = between(createdAt, now, f)
            var c = Comment(id: "seed-comment-\(commentNumber)", itemID: itemID, authorID: author, text: text,
                            createdAt: at, replyToID: replyTo)
            commentNumber += 1
            if edited { c.editedAt = between(at, now, 0.3) }
            if deleted { c.deletedAt = between(at, now, 0.5) }
            c.reports = reportedBy.map { CommentReport(memberID: $0, reportedAt: between(at, now, 0.6)) }
            out.comments.append(c)
            return c.id
        }

        for (n, post) in out.posts.enumerated() {
            let author = post.memberID
            func other(_ preferred: [String]) -> [String] { preferred.filter { $0 != author } }
            switch n % 3 {
            case 0:
                react(post.id, post.createdAt, other(["casey", "sam", "jordan"]).map { ($0, $0 == "jordan" ? "👏" : "🔥") })
                let commenters = other(["casey", "jordan", "riley"])
                let first = comment(post.id, post.createdAt, 0.3, commenters[0], "front row?? who even are you 😂")
                comment(post.id, post.createdAt, 0.35, author, "someone has to impress the prof 💅", replyTo: first)
                comment(post.id, post.createdAt, 0.4, commenters[1], "lol rip", deleted: true)
            case 1:
                react(post.id, post.createdAt, other(["alex", "riley", "casey"]).map { ($0, $0 == "casey" ? "😂" : "🔥") })
                let commenters = other(["jordan", "sam", "casey"])
                comment(post.id, post.createdAt, 0.4, commenters[0], "nerd alert 🤓", reportedBy: ["riley"])
                let second = comment(post.id, post.createdAt, 0.5, commenters[1], "save me a seat next time",
                                     edited: true)
                comment(post.id, post.createdAt, 0.55, author, "deal, 9:55 sharp ⏰", replyTo: second)
            default:
                react(post.id, post.createdAt, other(["riley", "alex"]).map { ($0, "👀") })
            }
        }
        if let c = out.cancellations.first {
            react(FeedItem.cancellationID(c.id), c.postedAt, [("jordan", "🤔"), ("sam", "🧢")])
            comment(FeedItem.cancellationID(c.id), c.postedAt, 0.2, "alex", "convenient timing 🤨")
        }
        return out
    }
}
