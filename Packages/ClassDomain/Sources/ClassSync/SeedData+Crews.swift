import Foundation
import ClassDomain

/// Fake data with several Crews, so the screens can be tried without Firebase.
///
/// - The first is the usual seed (`generate`): bet, vote, badges, selfies, a class that's off.
/// - The second is Lab Rats from the mockups: Jo is exactly one class ahead of me. No bet.
/// - With `count: 10`, eight more for the long Crew list, ranked as in
///   `docs/design/screens/01-home-ten-crews-list.jpg`.
///
/// Alex ("me") is in all of them with the same attendance, but Alex's photos went only to the first:
/// the others see "went" (`classPhotoTaken`, no photo id) and none of Alex's posts or pins.
extension SeedData {
    /// - Parameter count: how many Crews (1…10): 2 by default, 10 for the long list.
    public static func crews(now: Date, calendar: Calendar, weeks: Int = defaultWeeks, seed: UInt64 = 2026,
                             count: Int = 2) -> [Output] {
        let first = generate(now: now, calendar: calendar, weeks: weeks, seed: seed)
        let others = smallCrews.prefix(max(0, count - 1)).enumerated().map { i, spec in
            smallCrew(spec, number: i + 2, from: first, now: now, calendar: calendar)
        }
        return [first] + others
    }

    /// A Crew described by where I stand in it this week.
    struct SmallCrew {
        var name: String
        /// Best first; the last one is right above me.
        var above: [String] = []
        /// How many classes I'm behind the last of `above`.
        var behind = 1
        /// Right below me first.
        var below: [String]
        /// How many classes the first of `below` is behind me.
        var ahead = 1
        /// Friends' photos this week.
        var photos = 0
    }

    static let smallCrews: [SmallCrew] = [
        SmallCrew(name: "Lab Rats", above: ["Jo"], behind: 1, below: ["Priya", "Oscar", "Ria", "Dev"], photos: 3),
        SmallCrew(name: "Roomies", below: ["Lena", "Tomas", "Nia"], ahead: 2, photos: 1),
        SmallCrew(name: "Track Team", above: ["Kai", "Ruby", "Eli"], behind: 2, below: ["Omar", "Fay"], photos: 2),
        SmallCrew(name: "Chem Study", below: ["Hugo", "Iris", "Wes"], ahead: 1, photos: 1),
        SmallCrew(name: "Book Club", above: ["Bea", "Ana"], behind: 1, below: ["Cal"]),
        SmallCrew(name: "Dorm 4B", above: ["Theo"], behind: 1, below: ["Uma", "Vic"]),
        SmallCrew(name: "Band", above: ["Gus", "Pia", "Sol", "Mia"], behind: 2, below: ["Quinn"]),
        SmallCrew(name: "Soccer", above: ["Max", "Ivy", "Leo", "Ada", "Zoe"], behind: 1, below: ["Finn"]),
        SmallCrew(name: "Film Club", below: ["Nell", "Otto"], ahead: 3),
    ]

    static let smallCrewClasses = ["BIO 201", "CHEM 110", "STAT 200", "ECON 101", "HIST 120", "PHYS 151"]
    static let smallCrewCaptions = ["front row for once, don't get used to it", "lab goggles stay on 🥽",
                                    "still awake, barely ☕"]

    /// Friends' attendance is made to measure around mine: with `m` of my `c` classes missed, someone
    /// who missed `m` of `c + k` is `k` classes ahead (`Motivation.classesBehind`). Exact once I have a
    /// miss this week (`shapeMyWeek` gives me one, usually on Monday afternoon); before that only the
    /// people are right, not the gaps.
    static func smallCrew(_ spec: SmallCrew, number: Int, from first: Output, now: Date, calendar: Calendar) -> Output {
        let groupID = "circle-\(number)"
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        let me = first.members[0].id
        let mine = first.summaries.filter { $0.memberID == me }.map { CrewFanout.summary($0, photoVisible: false) }
        let myLine = Scoring.score(for: me, sessions: mine, in: week, at: now)
        let counted = myLine.countedCount, missed = counted - myLine.attendedCount

        // This week, best first. Everyone further above me has missed nothing.
        var lines: [(name: String, counted: Int, missed: Int)] = []
        for (i, name) in spec.above.enumerated() {
            let further = spec.above.count - 1 - i
            lines.append((name: name, counted: counted + spec.behind + further, missed: further == 0 ? missed : 0))
        }
        for (i, name) in spec.below.enumerated() {
            lines.append((name: name, counted: max(1, 2 * counted - spec.ahead), missed: max(1, 2 * missed) + i))
        }

        var meHere = first.members[0]
        meHere.pinnedPhotos = []   // pins point at photos this Crew never got
        let members = [meHere] + lines.map { Member(id: $0.name.lowercased(), displayName: $0.name) }

        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: calendar)
        var summaries = mine
        for (i, line) in lines.enumerated() {
            let id = line.name.lowercased()
            summaries += smallCrewSessions(id, offset: i, counted: line.counted, missed: line.missed,
                                           in: week, now: now, calendar: calendar)
            summaries += smallCrewSessions(id, offset: i, counted: 9, missed: 1 + i % 3,
                                           in: lastWeek, now: now, calendar: calendar)
        }

        // Photos: the person right above me first, then the ones below.
        var posts: [FeedItem] = []
        var selfies: [String: Data] = [:]
        let posters = (Array(spec.above.suffix(1)) + spec.below).prefix(spec.photos).map { $0.lowercased() }
        for (i, id) in posters.enumerated() {
            guard let s = summaries.lastIndex(where: {
                $0.memberID == id && week.start <= $0.scheduledStart && $0.status == .verified
            }) else { continue }
            let photoID = "seed-\(groupID)-photo-\(i + 1)"
            summaries[s].photoID = photoID
            posts.append(FeedItem(id: FeedItem.photoID(photoID), memberID: id,
                                  createdAt: summaries[s].scheduledStart.addingTimeInterval(Double(8 + 9 * i) * 60),
                                  kind: .photo(photoID: photoID, sessionID: summaries[s].id,
                                               caption: smallCrewCaptions[i % smallCrewCaptions.count]),
                                  song: i % 3 == 0 ? FakeSongSearch.seeded(i / 3) : nil))
            if i % 2 == 0 { selfies[photoID] = selfieJPEG }
        }

        // The first photo gets a reaction from everyone else, and a comment with its reply.
        var reactions: [Reaction] = []
        var comments: [Comment] = []
        if let post = posts.first {
            let others = lines.map { $0.name.lowercased() }.filter { $0 != post.memberID }
            func at(_ f: Double) -> Date { post.createdAt.addingTimeInterval(now.timeIntervalSince(post.createdAt) * f) }
            for (k, id) in others.enumerated() {
                reactions.append(Reaction(itemID: post.id, memberID: id, emoji: k % 2 == 0 ? "🔥" : "😂",
                                          createdAt: at(0.1 + 0.05 * Double(k))))
            }
            let texts = ["who are you and what have you done", "save me a seat next time"]
            for (k, (id, text)) in zip(others, texts).enumerated() {
                comments.append(Comment(id: "seed-\(groupID)-comment-\(k + 1)", itemID: post.id, authorID: id, text: text,
                                        createdAt: at(0.4 + 0.1 * Double(k))))
            }
            if let answered = comments.first {
                comments.append(Comment(id: "seed-\(groupID)-reply-1", itemID: post.id, authorID: post.memberID,
                                        text: "new semester, new me 💅", createdAt: at(0.7), replyToID: answered.id))
            }
        }

        let group = FriendGroup(id: groupID, name: spec.name, memberIDs: members.map(\.id), agreement: "")
        return Output(group: group, members: members,
                      summaries: summaries.sorted { ($0.scheduledStart, $0.memberID) < ($1.scheduledStart, $1.memberID) },
                      terms: first.terms, season: first.season, posts: posts, reactions: reactions,
                      comments: comments, selfies: selfies)
    }

    /// `counted` classes in `week` that ended by `now`, the most recent ones (Mon–Fri, on the hour from
    /// 8:00 to 17:00), of which the oldest `missed` were missed. Fewer when the week is too young.
    static func smallCrewSessions(_ memberID: String, offset: Int, counted: Int, missed: Int, in week: DateInterval,
                                  now: Date, calendar: Calendar) -> [SessionSummary] {
        var slots: [(start: Date, hour: Int)] = []
        for day in 0..<5 {
            guard let date = calendar.date(byAdding: .day, value: day, to: week.start) else { continue }
            for hour in 8...17 {
                guard let start = calendar.date(byAdding: .hour, value: hour, to: date),
                      start.addingTimeInterval(50 * 60) <= now else { continue }
                slots.append((start: start, hour: hour))
            }
        }
        return slots.suffix(max(0, counted)).enumerated().map { i, slot in
            let label = smallCrewClasses[(slot.hour + offset) % smallCrewClasses.count]
            let classID = label.lowercased().replacingOccurrences(of: " ", with: "")
            let went = i >= missed
            return SessionSummary(id: "\(classID)-\(slot.hour)-\(memberID):\(dayKey(slot.start, calendar))",
                                  memberID: memberID, classID: classID, classLabel: label,
                                  scheduledStart: slot.start, scheduledEnd: slot.start.addingTimeInterval(50 * 60),
                                  minutesPresent: went ? 50 : 0, status: went ? .verified : .missed)
        }
    }
}
