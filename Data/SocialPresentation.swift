import Foundation
import ClassDomain
import ClassSync

// Pure logic behind the social screens: what a row shows, which buttons it offers, what an error
// says. No SwiftUI, no clock, no storage, so `SocialPresentationTests` covers it on CI.

// MARK: - Errors

enum SocialErrorText {
    /// The line to show inline under the control that failed.
    static func message(for error: Error) -> String {
        if let e = error as? SocialError { return e.message }
        if let e = error as? CommentValidationError { return e.message }
        if let e = error as? SyncError {
            switch e {
            case .notCurrentMember: return "You can only post your own classes."
            case .emptyPhoto: return "The photo was empty. Take it again."
            }
        }
        return "That didn't go through. Check your connection and try again."
    }

    static let notInCircle = "Join a circle first (or turn on fake data in Settings → Debug)."
}

// MARK: - Comments

/// The comment composer's live state: word counter, inline rule error, send button.
/// Counting and rules come from `ClassDomain.Comments`; nothing is re-implemented here.
struct CommentDraft: Equatable {
    var text: String = ""

    var wordCount: Int { Comments.wordCount(text) }
    var limit: Int { Comments.maxWords }
    var error: CommentValidationError? { Comments.check(text) }
    var canSend: Bool { error == nil }
    var isOverLimit: Bool { wordCount > limit }
    var counterText: String { "\(wordCount)/\(limit)" }

    /// What to show under the field while typing. Nothing for an empty field (no nagging
    /// before the first letter).
    var inlineMessage: String? {
        guard let error, error != .empty else { return nil }
        return error.message
    }
}

// MARK: - Reactions

struct ReactionChip: Identifiable, Hashable {
    var emoji: String
    var count: Int
    var isMine: Bool
    var id: String { emoji }
}

enum ReactionBarModel {
    /// The quick row. Any single emoji works; these are one tap away.
    static let quick = ["🔥", "😂", "💀", "👏", "👀", "🫡", "🧢", "😭"]

    /// Reactions already on the item, in the domain's order, with my own highlighted.
    static func chips(_ counts: [ReactionCount], me: String?) -> [ReactionChip] {
        counts.map { c in ReactionChip(emoji: c.emoji, count: c.count, isMine: me.map { c.includes($0) } ?? false) }
    }

    /// Tap behaviour: true = the tap removes my reaction, false = it adds one.
    static func tapRemoves(_ emoji: String, counts: [ReactionCount], me: String) -> Bool {
        counts.first { $0.emoji == emoji }?.includes(me) ?? false
    }

    /// Names for the long-press summary: "Sam, Riley".
    static func who(_ count: ReactionCount, names: [String: String]) -> String {
        count.memberIDs.map { names[$0] ?? $0 }.joined(separator: ", ")
    }
}

// MARK: - Time

enum TimeLeft {
    /// "2 d 3 h left", "5 h 10 min left", "12 min left", "closing now".
    static func text(until deadline: Date, now: Date) -> String {
        let seconds = deadline.timeIntervalSince(now)
        guard seconds > 60 else { return "closing now" }
        let minutes = Int(seconds / 60)
        let days = minutes / 1440, hours = (minutes % 1440) / 60, mins = minutes % 60
        if days > 0 { return hours > 0 ? "\(days) d \(hours) h left" : "\(days) d left" }
        if hours > 0 { return mins > 0 ? "\(hours) h \(mins) min left" : "\(hours) h left" }
        return "\(mins) min left"
    }
}

// MARK: - Feed copy

/// Stable across launches and devices (unlike `hashValue`): FNV-1a over the UTF-8 bytes.
enum StableHash {
    static func value(_ text: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in text.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01b3
        }
        return h
    }

    static func pick<T>(_ options: [T], for key: String) -> T {
        options[Int(value(key) % UInt64(options.count))]
    }
}

/// The cheeky lines. Picked by item id, so every phone shows the same line for the same post.
enum FeedCopy {
    static let missedQuips = [
        "The seat stayed warm. Nobody was in it.",
        "Attendance is a suggestion, apparently.",
        "The prof noticed. Probably.",
        "Bold strategy. Let's see if it pays off.",
        "The coffee fund thanks you for your service.",
        "Somewhere a lecture happened without them.",
        "Bed 1, class 0.",
    ]

    static let streakQuips = [
        "Pour one out. 🕯️",
        "From hero to zero.",
        "Back to day one.",
        "It was a good run.",
        "The flame is out. Relight it.",
    ]

    static func missedTitle(name: String, classLabel: String) -> String { "\(name) skipped \(classLabel)" }
    static func missedQuip(itemID: String) -> String { StableHash.pick(missedQuips, for: itemID) }

    static func lostStreakTitle(name: String, classLabel: String, length: Int) -> String {
        "\(name)'s \(length)-class streak in \(classLabel) is over"
    }
    static func streakQuip(itemID: String) -> String { StableHash.pick(streakQuips, for: itemID) }

    /// "Mon 14 – Sun 20 Dec" style header for the feed week.
    static func weekTitle(_ week: DateInterval) -> String {
        let last = week.end.addingTimeInterval(-1)
        return "\(week.start.formatted(.dateTime.weekday(.abbreviated).day())) – \(last.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))"
    }
}

// MARK: - Cancellations

struct CancellationPresentation: Equatable {
    enum Action: Hashable { case challenge, voteKeep, voteOverturn }
    enum Tone: Hashable { case open, voting, stands, overturned }

    var tone: Tone
    var statusTitle: String
    /// Time left, the challenge or the outcome, in one line.
    var statusDetail: String
    var tally: VoteTally?
    /// My current vote: true = keep, false = overturn, nil = none.
    var myVote: Bool?
    var actions: [Action]
    var isMine: Bool

    init(_ c: Cancellation, status: CancellationStatus, me: String?, memberIDs: [String],
         names: [String: String], now: Date) {
        let poster = names[c.posterID] ?? c.posterID
        let mine = c.posterID == me
        isMine = mine
        myVote = c.challenge?.votes.last { $0.memberID == me }?.keepCancellation
        let challenger = c.challenge.map { names[$0.challengerID] ?? $0.challengerID }
        switch status {
        case .challengeable(let deadline):
            tone = .open
            tally = nil
            statusTitle = "Unchallenged"
            statusDetail = mine
                ? "Friends can challenge it for \(TimeLeft.text(until: deadline, now: now).replacingOccurrences(of: " left", with: ""))."
                : "Smell a rat? \(TimeLeft.text(until: deadline, now: now)) to challenge."
            actions = mine || me == nil ? [] : [.challenge]
        case .voting(let t):
            tone = .voting
            tally = t
            statusTitle = "Challenged by \(challenger ?? "someone") · vote open"
            statusDetail = "\(t.overturn) overturn · \(t.keep) keep · \(t.overturnNeeded) needed to overturn · \(TimeLeft.text(until: t.deadline, now: now))"
            actions = mine || me == nil ? [] : [.voteKeep, .voteOverturn]
        case .stands:
            tone = .stands
            tally = Cancellations.tally(of: c, memberIDs: memberIDs)
            statusTitle = "Cancellation stands"
            statusDetail = c.challenge == nil
                ? "Nobody challenged it. The class doesn't count for \(poster)."
                : "The vote kept it (ties keep it). The class doesn't count for \(poster)."
            actions = []
        case .overturned:
            tone = .overturned
            tally = Cancellations.tally(of: c, memberIDs: memberIDs)
            statusTitle = "Overturned 🧢"
            statusDetail = "The circle voted it down. The class counts for \(poster) again."
            actions = []
        }
    }
}

/// Which of my sessions I can say were cancelled right now.
enum CancellationCandidates {
    /// Sessions in the posting window (a week ahead until 24 h after the end), not test classes,
    /// not already posted by me. One per session id, soonest-to-now first.
    static func eligible(sessions: [CancellationRequest], existing: [Cancellation], memberID: String,
                         now: Date) -> [CancellationRequest] {
        let posted = Set(existing.filter { $0.posterID == memberID }.map(\.sessionID))
        var seen = Set<String>()
        return sessions
            .filter { r in
                now >= r.scheduledStart.addingTimeInterval(-Cancellations.postAheadWindow)
                    && now <= r.scheduledEnd.addingTimeInterval(Cancellations.postAfterWindow)
                    && !posted.contains(r.sessionID)
                    && seen.insert(r.sessionID).inserted
            }
            .sorted { abs($0.scheduledStart.timeIntervalSince(now)) < abs($1.scheduledStart.timeIntervalSince(now)) }
    }

    /// My summarised sessions as requests (test classes skipped).
    static func requests(from summaries: [SessionSummary]) -> [CancellationRequest] {
        summaries.filter { !$0.isTest }.map { CancellationRequest(session: $0) }
    }
}

// MARK: - Proposals

struct ProposalPresentation: Equatable {
    var proposerName: String
    var acceptedNames: [String]
    var waitingNames: [String]
    var iAccepted: Bool
    var canAccept: Bool
    var canDecline: Bool
    /// "Decline", or "Withdraw" for my own proposal.
    var declineLabel: String
    /// When it would take effect if the last acceptance came now (week lock).
    var effectiveIfAgreedNow: Date

    init(_ p: SettingProposal, memberIDs: [String], names: [String: String], me: String?,
         now: Date, calendar: Calendar) {
        proposerName = names[p.proposerID] ?? p.proposerID
        acceptedNames = p.acceptedBy.filter { memberIDs.contains($0) }.map { names[$0] ?? $0 }
        waitingNames = p.waitingOn(memberIDs: memberIDs).map { names[$0] ?? $0 }
        let accepted = me.map { p.acceptedBy.contains($0) } ?? false
        iAccepted = accepted
        let isMember = me.map { memberIDs.contains($0) } ?? false
        canAccept = p.isOpen && isMember && !accepted
        canDecline = p.isOpen && isMember
        declineLabel = p.proposerID == me ? "Withdraw" : "Decline"
        effectiveIfAgreedNow = Proposals.effectiveDate(agreedAt: now, calendar: calendar)
    }
}

enum AgreementCopy {
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }

    /// The week-lock note shown next to every proposal.
    static func lockNote(now: Date, calendar: Calendar) -> String {
        "This week's rules are locked. A change everyone accepts now takes effect \(day(Proposals.effectiveDate(agreedAt: now, calendar: calendar)))."
    }

    static func seasonText(_ season: Season?) -> String {
        guard let season else { return "No season" }
        let last = season.end.addingTimeInterval(-1)
        let style: Date.FormatStyle = .dateTime.day().month(.abbreviated).year()
        return "\(season.name) · \(season.start.formatted(style)) – \(last.formatted(style))"
    }
}

// MARK: - Home overlay

/// What the circle's social state changes on Home: standing cancellations (excluded from
/// scoring), opt-out flags (badge on the leaderboard) and the group season.
struct HomeSocialOverlay {
    /// Changes to any of these re-run Home.
    struct Key: Hashable {
        var groupID: String
        var cancellations: [Cancellation]
        var optedOut: Set<String>
        var proposals: [SettingProposal]

        init(_ snap: GroupSnapshot) {
            groupID = snap.group.id
            cancellations = snap.cancellations
            optedOut = snap.optedOutMemberIDs
            proposals = snap.proposals
        }
    }

    var groupID: String
    var memberIDs: [String]
    var cancellations: [Cancellation]
    var optedOut: Set<String>
    /// The group season in force at the time the overlay was made (nil = none).
    var season: Season?

    init(snapshot: GroupSnapshot, at now: Date) {
        groupID = snapshot.group.id
        memberIDs = snapshot.group.memberIDs
        cancellations = snapshot.cancellations
        optedOut = snapshot.optedOutMemberIDs
        season = snapshot.settings(at: now).season
    }

    func members(_ members: [Member]) -> [Member] {
        members.map { m in
            var out = m
            out.optedOutOfMissedPosts = optedOut.contains(m.id)
            return out
        }
    }

    func summaries(_ summaries: [SessionSummary]) -> [SessionSummary] {
        Cancellations.apply(cancellations, to: summaries, memberIDs: memberIDs)
    }

    /// One source of truth for the season: the group's when there is a group, otherwise the
    /// one saved on this phone. The fake-data sample fills in when neither is set.
    static func season(groupSeason: Season?, inGroup: Bool, saved: Season?,
                       sample: Season?) -> (season: Season?, isSample: Bool) {
        let chosen = inGroup ? groupSeason : saved
        if let chosen { return (chosen, false) }
        return (sample, sample != nil)
    }
}

// MARK: - Profile pins

enum PinSync {
    /// My archive pins that the circle can see: only photos I shared (they have a shared id).
    static func pins(from records: [PhotoRecord]) -> [PinnedPhoto] {
        ProfilePins.normalised(records.compactMap { r in
            guard r.pinned, let id = r.sharedPhotoID else { return nil }
            return PinnedPhoto(photoID: id, classLabel: r.className, takenAt: r.takenAt, pinnedAt: r.pinnedAt ?? r.takenAt)
        })
    }
}

// MARK: - Agreement draft

/// The "propose a change" editor's live state. Rules from `Proposals.validateAgreement`.
struct AgreementDraft: Equatable {
    var text: String
    /// Unchanged from the Agreement in force (nothing to propose).
    var original: String

    var characterCount: Int { text.trimmingCharacters(in: .whitespacesAndNewlines).count }
    var limit: Int { Proposals.maxAgreementCharacters }
    var isUnchanged: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines) == original.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var error: String? {
        do {
            _ = try Proposals.validateAgreement(text)
            return nil
        } catch {
            return SocialErrorText.message(for: error)
        }
    }

    var canPropose: Bool { error == nil && !isUnchanged }
}
