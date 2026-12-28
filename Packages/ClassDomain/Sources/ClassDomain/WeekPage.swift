import Foundation

/// One award on a weekly page.
public struct WeekAward: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, Hashable, CaseIterable {
        /// `count`: classes attended right after missing one.
        case bestComeback
        /// `count`: classes in a row.
        case longestStreak
        /// `count`: percentage points up on the week before.
        case gettingBetter
        /// `count`: photos this week.
        case mostPhotos
        /// Light teasing: `count` classes missed, more than anyone else in the Crew.
        case mysteriousAbsence
    }

    public var memberID: String
    /// Their name when the page was made (they may leave the Crew later).
    public var name: String
    public var kind: Kind
    public var count: Int

    public init(memberID: String, name: String, kind: Kind, count: Int) {
        self.memberID = memberID
        self.name = name
        self.kind = kind
        self.count = count
    }

    public var id: String { "\(kind.rawValue)|\(memberID)" }
}

/// One finished week of one Crew as a yearbook page: the winner, a few awards and the photo of the week.
/// Complete in itself (names are copied in), because the feed it was made from is wiped. The phone keeps
/// it, with the photo next to it (the app's `WeekPageStore`), and the yearbook (stage 10) is built from
/// these. Nothing here is synced.
public struct WeekPage: Codable, Sendable, Hashable, Identifiable {
    public struct Person: Codable, Sendable, Hashable {
        public var memberID: String
        public var name: String
        /// Classes attended and counted that week.
        public var attended: Int
        public var counted: Int

        public init(memberID: String, name: String, attended: Int, counted: Int) {
            self.memberID = memberID
            self.name = name
            self.attended = attended
            self.counted = counted
        }
    }

    public struct Photo: Codable, Sendable, Hashable {
        /// The shared photo's id in this Crew.
        public var photoID: String
        public var memberID: String
        public var name: String
        public var caption: String?
        public var classLabel: String?
        public var takenAt: Date
        /// The badge its author stuck on it, and where (nil: the default corner). Missing on pages saved
        /// before these existed.
        public var badge: BadgeKind?
        public var badgePosition: BadgePosition?

        /// Where to draw `badge`.
        public var shownBadgePosition: BadgePosition { badgePosition ?? .defaultCorner }

        public init(photoID: String, memberID: String, name: String, caption: String?, classLabel: String?, takenAt: Date,
                    badge: BadgeKind? = nil, badgePosition: BadgePosition? = nil) {
            self.photoID = photoID
            self.memberID = memberID
            self.name = name
            self.caption = caption
            self.classLabel = classLabel
            self.takenAt = takenAt
            self.badge = badge
            self.badgePosition = badgePosition
        }

        /// Tolerant: a badge this build doesn't know is left out.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            photoID = try c.decode(String.self, forKey: .photoID)
            memberID = try c.decode(String.self, forKey: .memberID)
            name = try c.decode(String.self, forKey: .name)
            caption = try c.decodeIfPresent(String.self, forKey: .caption)
            classLabel = try c.decodeIfPresent(String.self, forKey: .classLabel)
            takenAt = try c.decode(Date.self, forKey: .takenAt)
            badge = ((try? c.decodeIfPresent(String.self, forKey: .badge)) ?? nil).flatMap(BadgeKind.init(rawValue:))
            badgePosition = (try? c.decodeIfPresent(BadgePosition.self, forKey: .badgePosition)) ?? nil
        }
    }

    public struct Stake: Codable, Sendable, Hashable {
        /// The bet's text that week.
        public var text: String
        /// Who the bet was on (names as on the page). Empty: nobody.
        public var losers: [Person]
        /// How many were in the bet: with two or more, no losers means nobody was on the hook, not that the bet
        /// didn't load. Nil on pages of weeks under the old rules.
        public var people: Int?

        public init(text: String, losers: [Person], people: Int? = nil) {
            self.text = text
            self.losers = losers
            self.people = people
        }
    }

    public static let currentFormat = 1

    /// `currentFormat` when written. Later formats only add optional fields.
    public var format: Int
    public var crewID: String
    public var crewName: String
    /// The Monday, "2026-12-14" (local). Sorts by date; also the file name.
    public var weekID: String
    public var weekStart: Date
    /// The next Monday 00:00.
    public var weekEnd: Date
    /// "Week 15" (`WeekPages.weekNumber`).
    public var weekNumber: Int
    /// Rank 1, several when tied. Empty: nobody went to a single class, so nobody won.
    public var winners: [Person]
    public var awards: [WeekAward]
    /// Nil: nobody posted a photo.
    public var photo: Photo?
    /// Nil: the Crew had no bet that week.
    public var stake: Stake?
    /// Whose results weren't all in when the page was made (`Recap.notAllIn`). Nil: everyone's were, or it's an
    /// older page.
    public var notAllIn: [Person]?

    public init(crewID: String, crewName: String, weekID: String, weekStart: Date, weekEnd: Date, weekNumber: Int,
                winners: [Person], awards: [WeekAward], photo: Photo?, stake: Stake?, notAllIn: [Person]? = nil) {
        format = Self.currentFormat
        self.crewID = crewID
        self.crewName = crewName
        self.weekID = weekID
        self.weekStart = weekStart
        self.weekEnd = weekEnd
        self.weekNumber = weekNumber
        self.winners = winners
        self.awards = awards
        self.photo = photo
        self.stake = stake
        self.notAllIn = notAllIn
    }

    public var id: String { "\(crewID)|\(weekID)" }

    /// Everybody named on it.
    public var memberIDs: Set<String> {
        Set(winners.map(\.memberID) + awards.map(\.memberID) + (stake?.losers.map(\.memberID) ?? []) + [photo?.memberID].compactMap { $0 })
            .union((notAllIn ?? []).map(\.memberID))
    }

    /// Tolerant: awards this build doesn't know (written by a newer one) are skipped, not the page.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Int.self, forKey: .format)
        crewID = try c.decode(String.self, forKey: .crewID)
        crewName = try c.decode(String.self, forKey: .crewName)
        weekID = try c.decode(String.self, forKey: .weekID)
        weekStart = try c.decode(Date.self, forKey: .weekStart)
        weekEnd = try c.decode(Date.self, forKey: .weekEnd)
        weekNumber = try c.decode(Int.self, forKey: .weekNumber)
        winners = try c.decode([Person].self, forKey: .winners)
        awards = try c.decode([KnownAward].self, forKey: .awards).compactMap(\.award)
        photo = try c.decodeIfPresent(Photo.self, forKey: .photo)
        stake = try c.decodeIfPresent(Stake.self, forKey: .stake)
        notAllIn = try c.decodeIfPresent([Person].self, forKey: .notAllIn)
    }

    private struct KnownAward: Decodable {
        var award: WeekAward?
        init(from decoder: Decoder) throws { award = try? WeekAward(from: decoder) }
    }
}

extension Recap {
    /// The winners to show: nobody wins a period in which nobody went to a class, whatever the ranking
    /// makes of that.
    public var crowned: [String] {
        (leaderboard.first?.score.attendedCount ?? 0) > 0 ? winners : []
    }
}

/// Builds weekly pages from a weekly recap.
public enum WeekPages {
    public static let maxAwards = 3
    /// Mysterious absence needs at least this many misses.
    public static let absenceMinimum = 2
    /// Most photos needs at least this many.
    public static let photosMinimum = 2
    /// This many weeks without a single class (a semester break) starts the week count again.
    public static let breakWeeks = 3

    /// The page for a weekly recap. Nil for other periods and for a week in which nothing counted.
    ///
    /// - Parameters:
    ///   - sessions, posts, reactions, comments: the Crew's, as the recap was built from.
    ///   - season: the Crew's season that week, if any: its first week is week 1.
    public static func page(from recap: Recap, crewID: String, crewName: String, names: [String: String],
                            sessions: [SessionSummary], posts: [FeedItem], reactions: [Reaction], comments: [Comment],
                            season: Season? = nil, calendar: Calendar) -> WeekPage? {
        guard recap.period == .week, recap.hasActivity else { return nil }
        func name(_ id: String) -> String { names[id] ?? "Someone" }
        func person(_ id: String) -> WeekPage.Person {
            let score = recap.leaderboard.first { $0.memberID == id }?.score
            return .init(memberID: id, name: name(id), attended: score?.attendedCount ?? 0, counted: score?.countedCount ?? 0)
        }
        let best = WeekReel.ranked(posts: posts, reactions: reactions, comments: comments, in: recap.interval).first
        let photo = best.flatMap { item -> WeekPage.Photo? in
            guard case .photo(let photoID, let sessionID, let caption) = item.kind else { return nil }
            let label = sessions.first { $0.memberID == item.memberID && $0.id == sessionID }?.classLabel
            return .init(photoID: photoID, memberID: item.memberID, name: name(item.memberID),
                         caption: caption.flatMap { $0.isEmpty ? nil : $0 }, classLabel: label, takenAt: item.createdAt,
                         badge: item.badge, badgePosition: item.badge == nil ? nil : item.badgePosition)
        }
        return WeekPage(crewID: crewID, crewName: crewName, weekID: weekID(recap.interval.start, calendar: calendar),
                        weekStart: recap.interval.start, weekEnd: recap.interval.end,
                        weekNumber: weekNumber(of: recap.interval, season: season, sessions: sessions, calendar: calendar),
                        winners: recap.crowned.map(person),
                        awards: awards(recap, posts: posts).map {
                            WeekAward(memberID: $0.memberID, name: name($0.memberID), kind: $0.kind, count: $0.count)
                        },
                        photo: photo,
                        stake: recap.stake.map {
                            .init(text: $0.text, losers: $0.onTheHook.map(person),
                                  people: ScoringRules.rules(for: recap.interval) == .fair ? $0.inTheBet.count : nil)
                        },
                        notAllIn: recap.notAllIn.isEmpty ? nil : recap.notAllIn.map(person))
    }

    /// May a page that was just made take the place of the `saved` one of the same week? Not when it would
    /// lose something the feed or the Crew no longer has:
    /// - someone named on the saved page left the Crew (they'd vanish from their own week);
    /// - the saved page has a photo and the Crew now has no posts at all for that week, or it has a bet
    ///   (or says who it was on) and there's none (nobody) now: a part that couldn't be loaded counts as empty.
    ///   A bet that did load and is on nobody (`Stake.people`) is a real result.
    public static func mayReplace(_ saved: WeekPage?, with new: WeekPage, memberIDs: [String], hasPosts: Bool) -> Bool {
        guard let saved else { return true }
        guard saved.memberIDs.isSubset(of: memberIDs) else { return false }
        if saved.photo != nil, !hasPosts { return false }
        guard let stake = saved.stake else { return true }
        guard let newStake = new.stake else { return false }
        return stake.losers.isEmpty || !newStake.losers.isEmpty || (newStake.people ?? 0) >= 2
    }

    /// Up to `maxAwards`, at most one each so more people get one. An award always goes to who really
    /// earned it: if they have one already it's left out, not passed on. The teasing one comes last,
    /// never to a winner.
    static func awards(_ recap: Recap, posts: [FeedItem]) -> [(memberID: String, kind: WeekAward.Kind, count: Int)] {
        var candidates: [(memberID: String, kind: WeekAward.Kind, count: Int)] = []
        if let c = recap.biggestComeback { candidates.append((c.memberID, .bestComeback, c.count)) }
        if let s = recap.longestStreak { candidates.append((s.memberID, .longestStreak, s.length)) }
        if let m = recap.mostImproved, m.points >= Badges.gettingBetterMinimumPoints {
            candidates.append((m.memberID, .gettingBetter, Int(m.points.rounded())))
        }
        let members = Set(recap.leaderboard.map(\.memberID))
        var photos: [String: Int] = [:]
        for item in posts where recap.interval.start <= item.createdAt && item.createdAt < recap.interval.end {
            if case .photo = item.kind, members.contains(item.memberID) { photos[item.memberID, default: 0] += 1 }
        }
        if let (id, n) = aloneAtTheTop(photos), n >= photosMinimum { candidates.append((id, .mostPhotos, n)) }
        let missed = Dictionary(recap.leaderboard.map { ($0.memberID, $0.score.countedCount - $0.score.attendedCount) },
                                uniquingKeysWith: { a, _ in a })
        if let (id, n) = aloneAtTheTop(missed), n >= absenceMinimum, !recap.winners.contains(id) {
            candidates.append((id, .mysteriousAbsence, n))
        }
        var given = Set<String>()
        return Array(candidates.filter { given.insert($0.memberID).inserted }.prefix(maxAwards))
    }

    /// The one with the highest count, or nil when it's shared.
    private static func aloneAtTheTop(_ counts: [String: Int]) -> (String, Int)? {
        guard let top = counts.values.max() else { return nil }
        let holders = counts.filter { $0.value == top }
        return holders.count == 1 ? holders.first.map { ($0.key, $0.value) } : nil
    }

    /// "2026-12-14" for a week's Monday.
    public static func weekID(_ monday: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: monday)
        func pad(_ n: Int?, _ width: Int) -> String {
            let s = String(n ?? 0)
            return String(repeating: "0", count: max(0, width - s.count)) + s
        }
        return "\(pad(c.year, 4))-\(pad(c.month, 2))-\(pad(c.day, 2))"
    }

    /// Which week of the semester it is, from 1: counted from the Crew's season when the week is in one,
    /// otherwise from the Crew's first week with a class since the last break of `breakWeeks` weeks.
    public static func weekNumber(of week: DateInterval, season: Season?, sessions: [SessionSummary],
                                  calendar: Calendar) -> Int {
        func weeks(from start: Date) -> Int {
            let days = calendar.dateComponents([.day], from: start, to: week.start).day ?? 0
            return Int((Double(days) / 7).rounded()) + 1
        }
        if let season, season.isValid, season.start < week.end, week.start < season.end {
            return max(1, weeks(from: Scoring.weekInterval(containing: season.start, calendar: calendar).start))
        }
        let mondays = Set(sessions.filter { !$0.isTest && $0.scheduledStart < week.end }
            .map { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar).start })
            .union([week.start]).sorted(by: >)
        var first = week.start
        for monday in mondays {
            guard weeks(from: monday) - weeks(from: first) <= breakWeeks else { break }
            first = monday
        }
        return max(1, weeks(from: first))
    }
}
