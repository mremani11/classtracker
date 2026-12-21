import Foundation
import ClassDomain

/// The seeded social layer for the current week: photo posts, a missed-class post with
/// reactions and comments (one deleted, one reported), a pending Agreement proposal, an agreed
/// season change waiting for Monday, a challenged cancellation with votes in progress, and a
/// member who opted out of missed-class posts. Deterministic: derived from `now` and the
/// seeded sessions only, no randomness. Every object passes the same rules the live commands
/// enforce (tests check that).
extension SeedData {
    struct Social {
        var posts: [FeedItem] = []
        var reactions: [Reaction] = []
        var comments: [Comment] = []
        var cancellations: [Cancellation] = []
        var proposals: [SettingProposal] = []
        var optedOut: Set<String> = []
    }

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

        // Jordan opted out of missed-class posts (the leaderboard flags it).
        out.optedOut = ["jordan"]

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

        // 2. Casey missed their first class of the week: the missed-class auto-post.
        var missed: SessionSummary?
        if let i = summaries.firstIndex(where: { $0.memberID == "casey" && thisWeek($0) && $0.id != cancelledSessionID }) {
            summaries[i].status = .missed
            summaries[i].minutesPresent = min(12, max(0, summaries[i].scheduledMinutes / 2 - 1))
            summaries[i].photoID = nil
            summaries[i].resolutionNote = nil
            missed = summaries[i]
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
        out.posts = summaries.filter { thisWeek($0) && $0.photoID != nil }.map { s in
            FeedItem(id: FeedItem.photoID(s.photoID!), memberID: s.memberID,
                     createdAt: s.scheduledStart.addingTimeInterval(17 * 60),
                     kind: .photo(photoID: s.photoID!, sessionID: s.id))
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
        func comment(_ itemID: String, _ createdAt: Date, _ f: Double, _ author: String, _ text: String,
                     deleted: Bool = false, reportedBy: [String] = []) {
            let at = between(createdAt, now, f)
            var c = Comment(id: "seed-comment-\(commentNumber)", itemID: itemID, authorID: author, text: text, createdAt: at)
            commentNumber += 1
            if deleted { c.deletedAt = between(at, now, 0.5) }
            c.reports = reportedBy.map { CommentReport(memberID: $0, reportedAt: between(at, now, 0.6)) }
            out.comments.append(c)
        }

        if let m = missed {
            let id = FeedItem.missedClassID(memberID: m.memberID, sessionID: m.id)
            let at = Feed.missedAt(m)
            react(id, at, [("sam", "😂"), ("riley", "😂"), ("alex", "💀"), ("jordan", "🫡")])
            comment(id, at, 0.2, "sam", "\(m.classLabel) misses you already 😭")
            comment(id, at, 0.3, "riley", "Coffee is on you Monday ☕☕")
            comment(id, at, 0.4, "jordan", "lol rip", deleted: true)
            comment(id, at, 0.5, "casey", "I was sick 🤒 leave me alone")
        }
        for (n, post) in out.posts.enumerated() {
            switch n % 3 {
            case 0:
                react(post.id, post.createdAt, [("casey", "🔥"), ("sam", "🔥"), ("jordan", "👏")])
                comment(post.id, post.createdAt, 0.3, "casey", "front row?? who even are you")
            case 1:
                react(post.id, post.createdAt, [("alex", "❤️"), ("riley", "🔥")])
                comment(post.id, post.createdAt, 0.4, "jordan", "nerd alert 🤓", reportedBy: ["riley"])
            default:
                react(post.id, post.createdAt, [("riley", "👀")])
            }
        }
        if let c = out.cancellations.first {
            react(FeedItem.cancellationID(c.id), c.postedAt, [("jordan", "🤔"), ("sam", "🧢")])
            comment(FeedItem.cancellationID(c.id), c.postedAt, 0.2, "alex", "convenient timing 🤨")
        }
        return out
    }
}
