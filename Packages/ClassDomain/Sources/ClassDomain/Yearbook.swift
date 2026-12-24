import Foundation

/// What somebody is remembered for in a yearbook.
public struct YearbookAward: Codable, Sendable, Hashable {
    /// In the order one is picked when somebody earned several. The teasing ones come last: only for who
    /// earned nothing else.
    public enum Kind: String, Codable, Sendable, Hashable, CaseIterable {
        /// Every class of the semester (`count` of them).
        case neverMissedAClass
        /// Went to the most classes before 9:00 (`count`), and to more of them than they missed.
        case mostLikelyToBeEarly
        /// Went right after missing one most often (`count`).
        case bestComeback
        /// Every Friday class, on `count` Fridays.
        case neverMissedAFriday
        /// `count` weeks.
        case wonTheMostWeeks
        /// `count` classes with a photo.
        case mostPhotos
        /// `count` classes in a row, of one course.
        case longestStreak
        /// `count` percentage points up in the second half.
        case gettingBetter
        /// Teasing: missed the most classes before 9:00 (`count`).
        case fiveMoreMinutes
        /// Teasing: missed the most classes (`count`).
        case mysteriousAbsence

        public var isTeasing: Bool { self == .fiveMoreMinutes || self == .mysteriousAbsence }
    }

    public var kind: Kind
    public var count: Int

    public init(kind: Kind, count: Int) {
        self.kind = kind
        self.count = count
    }
}

/// One Crew's semester as a printed book. Complete in itself (names and pictures are copied in), so it stays
/// the same when somebody leaves the Crew or changes their picture. The phone keeps it (the app's
/// `YearbookStore`); it's never synced. When this changes, only add optional fields: saved books must
/// stay readable.
public struct Yearbook: Codable, Sendable, Hashable, Identifiable {
    public enum Term: String, Codable, Sendable, Hashable {
        case spring, summer, fall
    }

    public struct Person: Codable, Sendable, Hashable, Identifiable {
        public var memberID: String
        public var name: String
        public var attended: Int
        public var counted: Int
        /// Nil: they earned none of them.
        public var award: YearbookAward?
        /// Their profile picture then: a small JPEG.
        public var picture: Data?

        public init(memberID: String, name: String, attended: Int, counted: Int, award: YearbookAward? = nil, picture: Data? = nil) {
            self.memberID = memberID
            self.name = name
            self.attended = attended
            self.counted = counted
            self.award = award
            self.picture = picture
        }

        /// Tolerant: an award this build doesn't know is left out, not the book.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            memberID = try c.decode(String.self, forKey: .memberID)
            name = try c.decode(String.self, forKey: .name)
            attended = try c.decode(Int.self, forKey: .attended)
            counted = try c.decode(Int.self, forKey: .counted)
            award = (try? c.decodeIfPresent(YearbookAward.self, forKey: .award)) ?? nil
            picture = try c.decodeIfPresent(Data.self, forKey: .picture)
        }

        public var id: String { memberID }
    }

    /// One of my classes.
    public struct Square: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var classID: String
        public var label: String
        public var start: Date
        public var went: Bool
        /// My photo of it, on this phone.
        public var photoID: String?

        public init(id: String, classID: String, label: String, start: Date, went: Bool, photoID: String? = nil) {
            self.id = id
            self.classID = classID
            self.label = label
            self.start = start
            self.went = went
            self.photoID = photoID
        }
    }

    /// My own two pages.
    public struct Mine: Codable, Sendable, Hashable {
        public var memberID: String
        /// The longest run of weeks in which I went to every class. Weeks without classes don't end it.
        public var weeksInARow: Int
        /// Whose classes were at the same time as mine most often, when we both went. Several when tied.
        public var sameTime: [String]
        /// Set when the first class that was kept came well after the semester started.
        public var countsFrom: Date?
        /// Every class that counted, oldest first.
        public var classes: [Square]

        public init(memberID: String, weeksInARow: Int, sameTime: [String], countsFrom: Date?, classes: [Square]) {
            self.memberID = memberID
            self.weeksInARow = weeksInARow
            self.sameTime = sameTime
            self.countsFrom = countsFrom
            self.classes = classes
        }

        public var attended: Int { classes.filter(\.went).count }
        public var missed: Int { classes.count - attended }
    }

    public static let currentFormat = 1

    public var format: Int
    public var crewID: String
    public var crewName: String
    /// `Semester.id`; also the file name.
    public var semesterID: String
    public var start: Date
    /// Exclusive.
    public var end: Date
    /// "fall" of `year`. Nil: a whole school year, named after the year it ends in.
    public var term: Term?
    public var year: Int
    /// Everyone with a class that counted, best attendance first.
    public var people: [Person]
    /// Nil: I had no class that counted.
    public var mine: Mine?
    /// When it was first made.
    public var madeAt: Date

    public init(crewID: String, crewName: String, semesterID: String, start: Date, end: Date, term: Term?, year: Int,
                people: [Person], mine: Mine?, madeAt: Date) {
        format = Self.currentFormat
        self.crewID = crewID
        self.crewName = crewName
        self.semesterID = semesterID
        self.start = start
        self.end = end
        self.term = term
        self.year = year
        self.people = people
        self.mine = mine
        self.madeAt = madeAt
    }

    public var id: String { "\(crewID)|\(semesterID)" }

    /// My entry among the people.
    public var me: Person? { mine.flatMap { m in people.first { $0.memberID == m.memberID } } }

    public func overlaps(_ interval: DateInterval) -> Bool { start < interval.end && interval.start < end }
}

/// Makes yearbooks from the classes everyone's phone sent to the Crew. Pure.
public enum Yearbooks {
    // What an award needs at least. A whole semester counts, so more than for a week's.
    public static let everyClassMinimum = 8
    public static let earlyMinimum = 6
    public static let comebackMinimum = 2
    public static let fridaysMinimum = 4
    public static let weeksWonMinimum = 2
    public static let photosMinimum = 5
    public static let streakMinimum = 5
    /// Getting better: this many counted classes in each half (points as for the badge).
    public static let halfMinimum = 5
    public static let moreMinutesMinimum = 3
    public static let absenceMinimum = 5
    /// "Counts from": the first class came at least this long after the semester's start.
    static let lateStart: TimeInterval = 14 * 86_400
    /// A new book follows late changes (an overturned cancellation, a phone that was offline) this long.
    /// Then it's printed.
    static let settles: TimeInterval = 7 * 86_400

    /// - Parameters:
    ///   - members: the Crew's now. Who joined after the semester isn't in it; who left isn't either.
    ///   - sessions: everyone's, cancellations applied; mine with my archive's photo ids.
    /// - Returns: nil when nobody had a class that counted.
    public static func make(_ semester: Semester, crewID: String, crewName: String, members: [Member], me: String?,
                            sessions: [SessionSummary], calendar: Calendar, at now: Date) -> Yearbook? {
        let members = members.filter { ($0.joinedAt ?? .distantPast) < semester.end }
        let joined = Set(members.map(\.id))
        let sessions = sessions.filter { joined.contains($0.memberID) && semester.contains($0.scheduledStart) }
        let board = Scoring.leaderboard(memberIDs: members.map(\.id), sessions: sessions, in: semester.interval, at: now)
            .filter { $0.score.countedCount > 0 }
        guard !board.isEmpty else { return nil }

        let known = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let earned = awards(board.map(\.score), sessions: sessions, semester: semester, calendar: calendar, at: now)
        let people = board.map { entry in
            Yearbook.Person(memberID: entry.memberID, name: known[entry.memberID]?.displayName ?? "Someone",
                            attended: entry.score.attendedCount, counted: entry.score.countedCount,
                            award: earned[entry.memberID], picture: known[entry.memberID]?.profilePicture)
        }
        let named = name(semester, calendar: calendar)
        return Yearbook(crewID: crewID, crewName: crewName, semesterID: semester.id, start: semester.start, end: semester.end,
                        term: named.term, year: named.year, people: people,
                        mine: me.flatMap { mine($0, people: people, sessions: sessions, semester: semester, calendar: calendar, at: now) },
                        madeAt: now)
    }

    /// "fall 2026" by the middle of the semester; a stretch of more than 35 weeks is a whole year.
    static func name(_ semester: Semester, calendar: Calendar) -> (term: Yearbook.Term?, year: Int) {
        let interval = semester.interval
        if interval.duration > 35 * 7 * 86_400 {
            return (nil, calendar.component(.year, from: interval.end.addingTimeInterval(-1)))
        }
        let middle = interval.start.addingTimeInterval(interval.duration / 2)
        let term: Yearbook.Term
        switch calendar.component(.month, from: middle) {
        case 1...4: term = .spring
        case 5...8: term = .summer
        default: term = .fall
        }
        return (term, calendar.component(.year, from: middle))
    }

    // MARK: Awards

    /// At most one each. An award goes to who really earned it, several when tied, and is never passed on to
    /// the next in line: who earned several gets the first in `YearbookAward.Kind`'s order. "The most" says
    /// nothing when everybody has the same, and teasing is for one person or nobody.
    static func awards(_ scores: [ScoreLine], sessions: [SessionSummary], semester: Semester, calendar: Calendar,
                       at now: Date) -> [String: YearbookAward] {
        let ids = scores.map(\.memberID)
        let classes = Dictionary(grouping: sessions.filter { $0.scoringState(at: now).isCounted }, by: \.memberID)
        func went(_ s: SessionSummary) -> Bool { s.scoringState(at: now).isAttended }

        var earned: [YearbookAward.Kind: [String: Int]] = [:]
        func most(_ kind: YearbookAward.Kind, _ counts: [String: Int], atLeast minimum: Int) {
            guard ids.count > 1, let best = counts.values.max(), best >= minimum else { return }
            let holders = counts.filter { $0.value == best }
            guard holders.count < ids.count, !kind.isTeasing || holders.count == 1 else { return }
            earned[kind] = holders
        }

        var early: [String: Int] = [:], sleptIn: [String: Int] = [:], comebacks: [String: Int] = [:], photos: [String: Int] = [:]
        var streaks: [String: Int] = [:], gains: [String: Int] = [:], missed: [String: Int] = [:]
        let middle = semester.start.addingTimeInterval(semester.interval.duration / 2)
        for line in scores {
            let id = line.memberID, mine = classes[id] ?? []
            missed[id] = line.countedCount - line.attendedCount
            if missed[id] == 0, line.countedCount >= everyClassMinimum {
                earned[.neverMissedAClass, default: [:]][id] = line.countedCount
            }
            let mornings = mine.filter { Badges.isEarlyClass($0, calendar: calendar) }
            let up = mornings.filter(went).count
            sleptIn[id] = mornings.count - up
            if up > mornings.count - up { early[id] = up }
            comebacks[id] = Recaps.comebackCredits(for: id, sessions: mine, in: semester.interval, at: now).count
            photos[id] = mine.filter { went($0) && $0.hasClassPhoto }.count
            streaks[id] = Streaks.classStreaks(for: id, sessions: mine, at: now).values.map(\.best).max() ?? 0

            let fridays = mine.filter { calendar.component(.weekday, from: $0.scheduledStart) == 6 }
            let days = Set(fridays.map { calendar.startOfDay(for: $0.scheduledStart) }).count
            if days >= fridaysMinimum, fridays.allSatisfy(went) { earned[.neverMissedAFriday, default: [:]][id] = days }

            let before = mine.filter { $0.scheduledStart < middle }, after = mine.filter { $0.scheduledStart >= middle }
            if before.count >= halfMinimum, after.count >= halfMinimum {
                func percent(_ list: [SessionSummary]) -> Double { Double(list.filter(went).count) / Double(list.count) * 100 }
                let points = percent(after) - percent(before)
                if points >= Badges.gettingBetterMinimumPoints { gains[id] = Int(points.rounded()) }
            }
        }
        most(.mostLikelyToBeEarly, early, atLeast: earlyMinimum)
        most(.bestComeback, comebacks, atLeast: comebackMinimum)
        most(.wonTheMostWeeks, weeksWon(ids, sessions: sessions, calendar: calendar, at: now), atLeast: weeksWonMinimum)
        most(.mostPhotos, photos, atLeast: photosMinimum)
        most(.longestStreak, streaks, atLeast: streakMinimum)
        most(.gettingBetter, gains, atLeast: 1)
        most(.fiveMoreMinutes, sleptIn, atLeast: moreMinutesMinimum)
        most(.mysteriousAbsence, missed, atLeast: absenceMinimum)

        var out: [String: YearbookAward] = [:]
        for kind in YearbookAward.Kind.allCases {
            for (id, count) in earned[kind] ?? [:] where out[id] == nil { out[id] = YearbookAward(kind: kind, count: count) }
        }
        return out
    }

    /// Weeks at the top of the Crew, shared ones too. Nobody wins a week in which nobody went.
    private static func weeksWon(_ ids: [String], sessions: [SessionSummary], calendar: Calendar, at now: Date) -> [String: Int] {
        var won: [String: Int] = [:]
        let byWeek = Dictionary(grouping: sessions) { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar) }
        for (week, list) in byWeek {
            let board = Scoring.leaderboard(memberIDs: ids, sessions: list, in: week, at: now)
            for entry in board where entry.rank == 1 && entry.score.attendedCount > 0 { won[entry.memberID, default: 0] += 1 }
        }
        return won
    }

    // MARK: My pages

    static func mine(_ me: String, people: [Yearbook.Person], sessions: [SessionSummary], semester: Semester,
                     calendar: Calendar, at now: Date) -> Yearbook.Mine? {
        let counted = Streaks.counted(for: me, sessions: sessions, at: now)
        guard let first = counted.first else { return nil }
        let squares = counted.map {
            Yearbook.Square(id: $0.session.id, classID: $0.session.classID, label: $0.session.classLabel,
                            start: $0.session.scheduledStart, went: $0.attended, photoID: $0.session.photoID)
        }
        let byWeek = Dictionary(grouping: counted) { Scoring.weekInterval(containing: $0.session.scheduledStart, calendar: calendar).start }
        let perfect = byWeek.sorted { $0.key < $1.key }.map { week in week.value.allSatisfy { $0.attended } }
        let start = first.session.scheduledStart
        return Yearbook.Mine(memberID: me, weeksInARow: Streaks.run(perfect).best,
                             sameTime: sameTime(as: me, people: people, sessions: sessions, at: now),
                             countsFrom: start.timeIntervalSince(semester.start) >= lateStart ? start : nil, classes: squares)
    }

    /// Who sat in class at the same time as me most often: classes that overlap and that we both went to.
    /// Equally often: more minutes together. Still equal: all of them, unless that's everybody else (of two
    /// or more), which says nothing.
    static func sameTime(as me: String, people: [Yearbook.Person], sessions: [SessionSummary], at now: Date) -> [String] {
        let went = Dictionary(grouping: sessions.filter { $0.scoringState(at: now).isAttended }, by: \.memberID)
        let mine = went[me] ?? []
        let others = people.filter { $0.memberID != me }
        let together = others.map { person -> (name: String, classes: Int, minutes: Int) in
            var classes = 0, seconds: TimeInterval = 0
            let theirs = went[person.memberID] ?? []
            for a in mine {
                let shared = theirs.reduce(TimeInterval(0)) { sum, b in
                    sum + max(0, min(a.scheduledEnd, b.scheduledEnd).timeIntervalSince(max(a.scheduledStart, b.scheduledStart)))
                }
                if shared > 0 {
                    classes += 1
                    seconds += shared
                }
            }
            return (name: person.name, classes: classes, minutes: Int((seconds / 60).rounded()))
        }
        guard let best = together.max(by: { ($0.classes, $0.minutes) < ($1.classes, $1.minutes) }), best.classes > 0 else { return [] }
        let top = together.filter { $0.classes == best.classes && $0.minutes == best.minutes }
        return top.count > 1 && top.count == others.count ? [] : top.map(\.name)
    }

    // MARK: Keeping them

    /// Should a semester that is over be made (again)? Not once its book has settled.
    public static func isDue(_ semester: Semester, saved: Yearbook?, at now: Date) -> Bool {
        guard semester.isOver(at: now) else { return false }
        guard let saved, saved.end >= semester.end else { return true }
        return now < saved.madeAt.addingTimeInterval(settles)
    }

    /// The book to keep: the new one, unless it would lose somebody who left the Crew since, or my own pages.
    /// It stays as old as the first one.
    public static func keep(_ saved: Yearbook?, or new: Yearbook) -> Yearbook {
        guard let saved, saved.end >= new.end else { return new }
        let still = Set(new.people.map(\.memberID))
        guard saved.people.allSatisfy({ still.contains($0.memberID) }), saved.mine == nil || new.mine != nil else { return saved }
        var new = new
        new.madeAt = saved.madeAt
        return new
    }

    /// The books to show, newest semester first. Two of one Crew that overlap are the same semester with other
    /// dates: the one made last.
    public static func shelf(_ books: [Yearbook]) -> [Yearbook] {
        var out: [Yearbook] = []
        for book in books.sorted(by: { ($0.madeAt, $0.id) > ($1.madeAt, $1.id) })
        where !out.contains(where: { $0.crewID == book.crewID && $0.overlaps(DateInterval(start: book.start, end: max(book.start, book.end))) }) {
            out.append(book)
        }
        return out.sorted { a, b in a.start != b.start ? a.start > b.start : (a.crewName, a.id) < (b.crewName, b.id) }
    }
}
