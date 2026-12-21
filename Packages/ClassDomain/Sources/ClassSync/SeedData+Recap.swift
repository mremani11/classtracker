import Foundation
import ClassDomain

/// The seeded bet and last week's recap material. Deterministic: derived from `now` and the
/// seeded sessions only.
///
/// - **The bet:** Sam, Riley and Casey signed the Agreement long ago (in the bet); Jordan signed
///   this week (in from next Monday); Alex, the fake "you", hasn't signed, so the Sign button
///   shows.
/// - **A story in the history:** four weeks ago Sam skipped everything (three 8 a.m. Calculus
///   classes among them: Sleep-in Specialist), then attended everything the week after
///   (Comeback, and most likely Getting Better).
/// - **Last week's posts:** a photo from four members with reactions and comments, so last
///   week's recap has top posts. They sit outside this week's feed (it clears weekly).
extension SeedData {
    struct LastWeekSocial {
        var posts: [FeedItem] = []
        var reactions: [Reaction] = []
        var comments: [Comment] = []
    }

    /// Signers: three in the bet, Jordan pending (signed this week), Alex not signed.
    static func signatures(now: Date, calendar: Calendar) -> [AgreementSignature] {
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        let longAgo = calendar.date(byAdding: .day, value: -60, to: week.start)!
        var out = ["sam", "riley", "casey"].enumerated().map { i, id in
            let at = longAgo.addingTimeInterval(Double(i) * 3600)
            return AgreementSignature(memberID: id, signedAt: at,
                                      effectiveFrom: Proposals.effectiveDate(agreedAt: at, calendar: calendar))
        }
        let jordanAt = max(week.start, min(now, now.addingTimeInterval(-20 * 3600)))
        out.append(AgreementSignature(memberID: "jordan", signedAt: jordanAt,
                                      effectiveFrom: Proposals.effectiveDate(agreedAt: jordanAt, calendar: calendar)))
        return out
    }

    /// Sam's skipped week (4 weeks ago) and comeback week (3 weeks ago). Cancelled and test
    /// sessions are left alone.
    static func shapeHistory(_ summaries: inout [SessionSummary], firstMonday: Date, now: Date, calendar: Calendar) {
        let current = Scoring.weekInterval(containing: now, calendar: calendar)
        guard let skipStart = calendar.date(byAdding: .day, value: -28, to: current.start),
              skipStart >= firstMonday,
              let backStart = calendar.date(byAdding: .day, value: 7, to: skipStart) else { return }
        let skip = Scoring.weekInterval(containing: skipStart, calendar: calendar)
        let back = Scoring.weekInterval(containing: backStart, calendar: calendar)
        for i in summaries.indices where summaries[i].memberID == "sam" && !summaries[i].isCancelled && !summaries[i].isTest {
            let s = summaries[i]
            if skip.contains(s.scheduledStart) && s.scheduledStart < skip.end {
                summaries[i].status = .missed
                summaries[i].minutesPresent = 0
                summaries[i].photoID = nil
                summaries[i].resolutionNote = nil
            } else if back.start <= s.scheduledStart && s.scheduledStart < back.end {
                summaries[i].status = .verified
                summaries[i].minutesPresent = s.scheduledMinutes
                summaries[i].resolutionNote = nil
            }
        }
    }

    /// Photo posts for last week with reactions and comments, for last week's recap.
    static func lastWeekSocial(summaries: inout [SessionSummary], now: Date, calendar: Calendar) -> LastWeekSocial {
        var out = LastWeekSocial()
        let week = Recaps.lastFinishedWeek(before: now, calendar: calendar)
        let current = Scoring.weekInterval(containing: now, calendar: calendar)
        func between(_ a: Date, _ b: Date, _ f: Double) -> Date { a.addingTimeInterval(b.timeIntervalSince(a) * f) }

        // One photo each from Riley, Sam, Alex and Casey: their last attended session of the week.
        var photoNumber = 1
        for memberID in ["riley", "sam", "alex", "casey"] {
            guard let i = summaries.lastIndex(where: {
                $0.memberID == memberID && week.start <= $0.scheduledStart && $0.scheduledEnd <= week.end
                    && !$0.isCancelled && !$0.isTest && $0.status == .verified && $0.meetsHalfRule
            }) else { continue }
            let photoID = summaries[i].photoID ?? "seed-recap-photo-\(photoNumber)"
            photoNumber += 1
            summaries[i].photoID = photoID
            let s = summaries[i]
            out.posts.append(FeedItem(id: FeedItem.photoID(photoID), memberID: memberID,
                                      createdAt: s.scheduledStart.addingTimeInterval(12 * 60),
                                      kind: .photo(photoID: photoID, sessionID: s.id)))
        }

        // Engagement, most to least: Riley's post wins, then Sam's, then Alex's; Casey's gets one.
        let plan: [(reactions: [(String, String)], comments: [(String, String)])] = [
            ([("sam", "🔥"), ("alex", "🔥"), ("casey", "😂"), ("jordan", "👏")],
             [("sam", "front row at 8am?? respect"), ("jordan", "who are you and what did you do with Riley")]),
            ([("riley", "👀"), ("alex", "🫡"), ("casey", "🔥")],
             [("alex", "the comeback tour continues 🎤")]),
            ([("riley", "😂"), ("jordan", "💀")],
             [("sam", "sleepy face says it all")]),
            ([("alex", "👏")], []),
        ]
        var commentNumber = 1
        for (post, p) in zip(out.posts, plan) {
            let end = min(now, current.start)
            for (k, (member, emoji)) in p.reactions.enumerated() where member != post.memberID {
                out.reactions.append(Reaction(itemID: post.id, memberID: member, emoji: emoji,
                                              createdAt: between(post.createdAt, end, 0.05 + 0.05 * Double(k))))
            }
            for (k, (member, text)) in p.comments.enumerated() where member != post.memberID {
                out.comments.append(Comment(id: "seed-recap-comment-\(commentNumber)", itemID: post.id,
                                            authorID: member, text: text,
                                            createdAt: between(post.createdAt, end, 0.3 + 0.1 * Double(k))))
                commentNumber += 1
            }
        }
        return out
    }

    /// How many of `memberID`'s seeded classes haven't ended yet this week (test classes
    /// excluded): "3 left this week" in fake data mode.
    public static func classesLeftThisWeek(memberID: String, now: Date, calendar: Calendar) -> Int {
        guard let profile = profiles.first(where: { $0.member.id == memberID }) else { return 0 }
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        var count = 0
        var day = calendar.startOfDay(for: now)
        while day < week.end {
            let weekday = calendar.component(.weekday, from: day)
            for def in classes where !def.isTest && profile.classIDs.contains(def.id) && def.weekdays.contains(weekday) {
                if let end = calendar.date(byAdding: .minute, value: def.endMinute, to: day), end > now { count += 1 }
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return count
    }
}
