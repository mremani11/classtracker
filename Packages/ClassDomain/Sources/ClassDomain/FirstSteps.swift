import Foundation

/// What this phone knows about my timetable, for the screens that ask for one.
public enum TimetableState: Sendable, Hashable {
    /// It's there but can't be read (yet). Never "add your classes": they could be there.
    case unknown
    /// Nothing was ever added.
    case none
    /// Every class's term has ended.
    case over
    /// There are classes. `next`: the next one that will be on; nil when none comes up soon.
    case has(next: PlannedClass?)

    /// - Parameters:
    ///   - canBeRead: false when the timetable or its copy can't be opened.
    ///   - lastDays: the last day of term of every class I didn't delete. A term that hasn't started yet counts like any other.
    ///   - today: the start of today.
    public static func decide(canBeRead: Bool, lastDays: [Date], today: Date, next: PlannedClass?) -> TimetableState {
        guard canBeRead else { return .unknown }
        guard !lastDays.isEmpty else { return .none }
        return lastDays.contains { $0 >= today } ? .has(next: next) : .over
    }

    /// Whether "add your classes" is the thing to say.
    public var needsClasses: Bool {
        switch self {
        case .none, .over: return true
        case .unknown, .has: return false
        }
    }
}

/// What this phone found where my timetable is kept, in both places: the timetable itself, and the tracker's copy
/// of it, which all screens read.
public struct TimetableReading: Sendable, Hashable {
    /// The classes in the timetable itself. Deleted ones stay in it while they have a past.
    public struct Saved: Sendable, Hashable {
        public var live: Int
        public var deleted: Int

        public init(live: Int, deleted: Int) {
            self.live = live
            self.deleted = deleted
        }
    }

    public struct Meeting: Sendable, Hashable {
        public var lastDay: Date
        /// Of a class I deleted: only its past is left.
        public var isDeleted: Bool
        public var isTest: Bool

        public init(lastDay: Date, isDeleted: Bool = false, isTest: Bool = false) {
            self.lastDay = lastDay
            self.isDeleted = isDeleted
            self.isTest = isTest
        }
    }

    /// False until the phone was unlocked after a restart.
    public var isUnlocked: Bool
    /// False when days with a time of their own are there but can't be read.
    public var hasDayTimes: Bool
    /// Nil: can't be opened.
    public var saved: Saved?
    /// The tracker's copy. Nil: it's there but can't be read.
    public var tracker: [Meeting]?

    public init(isUnlocked: Bool, hasDayTimes: Bool, saved: Saved?, tracker: [Meeting]?) {
        self.isUnlocked = isUnlocked
        self.hasDayTimes = hasDayTimes
        self.saved = saved
        self.tracker = tracker
    }

    /// What gets a timetable that can't be read back.
    public enum Fix: Sendable, Hashable {
        /// It can be read.
        case none
        /// The Timetable screen says what is wrong and mends it.
        case openTimetable
        /// Write the tracker's copy again from the timetable.
        case writeTracker
        /// Nothing in the app can: try again later.
        case wait
    }

    public var fix: Fix {
        guard isUnlocked else { return .wait }
        guard hasDayTimes, let saved else { return .openTimetable }
        guard let tracker else { return saved.live + saved.deleted > 0 ? .writeTracker : .wait }
        // The classes are there, but the tracker hasn't got them.
        if saved.live > 0, !tracker.contains(where: { !$0.isTest && !$0.isDeleted }) { return .writeTracker }
        return .none
    }

    /// - Parameter countsTests: test classes count like real ones (Debug settings).
    public func state(today: Date, countsTests: Bool, next: PlannedClass?) -> TimetableState {
        .decide(canBeRead: fix == .none,
                lastDays: (tracker ?? []).filter { !$0.isDeleted && (countsTests || !$0.isTest) }.map(\.lastDay),
                today: today, next: next)
    }
}

extension CrewStanding {
    /// My place, for "#2". Nil: none yet, as no class of mine counts this week or there is nobody to be ahead of.
    public var place: Int? { mine.countedCount == 0 || neighbor == nil ? nil : rank }
}

/// What comes in once it's useful, and not before (decision D34).
public enum Unlocks {
    /// My percentage and streaks: from my first class that counts, attended or missed.
    public static func numbers(memberID: String, sessions: [SessionSummary], at now: Date) -> Bool {
        sessions.contains { $0.memberID == memberID && $0.scoringState(at: now).isCounted }
    }

    /// "Season" on "Your Crews": a season is a stretch of classes, so not before there are any. One that is set stays, and one
    /// that was suggested or comes on Monday (`hasChange`) shows it too: this is the only place to answer.
    ///
    /// - Parameter classCount: my classes; nil when the timetable can't be opened, as they could be there.
    public static func season(classCount: Int?, hasSeason: Bool, hasResults: Bool, hasChange: Bool = false) -> Bool {
        classCount != 0 || hasSeason || hasResults || hasChange
    }

    /// The test screens in Settings → More: asked for, or something in them is still on. That changes what the app shows,
    /// so there has to be a way to turn it off.
    ///
    /// - Parameter isFakeByHand: fake data was chosen; not when it's only there because I'm in no Crew.
    public static func testScreens(isAskedFor: Bool, isFakeByHand: Bool, countsTestClasses: Bool, hasTestClass: Bool) -> Bool {
        isAskedFor || isFakeByHand || countsTestClasses || hasTestClass
    }

    public enum BadgeEntry: Sendable, Hashable {
        /// I have some: my latest.
        case mine
        /// None yet, but this one is at least half way.
        case close(BadgeShelf.Goal)
    }

    /// Fewer classes than this isn't close to anything, however short the way is.
    static let closeFrom = 2

    /// The badges on Me. Nil: nothing to show yet.
    ///
    /// - Parameters:
    ///   - badges: mine, `worn`: what I wear, which can be from another Crew.
    ///   - lost: my classes whose result is lost: no badge comes for their week or month.
    ///   - coming: my classes that haven't got a summary yet, this week and this month.
    public static func badges(_ badges: [Badge], worn: [BadgeKind], memberID: String, sessions: [SessionSummary],
                              lost: [SessionSummary] = [], coming: (thisWeek: Int, thisMonth: Int), calendar: Calendar, at now: Date) -> BadgeEntry? {
        guard badges.isEmpty, worn.isEmpty else { return .mine }
        let shelf = BadgeShelf.build(badges: [], worn: [], memberID: memberID, sessions: sessions, lost: lost,
                                     comingThisMonth: coming.thisMonth, calendar: calendar, at: now)
        let thisWeek = Scoring.weekInterval(containing: now, calendar: calendar)
        let week = Scoring.score(for: memberID, sessions: sessions, in: thisWeek, at: now)
        let canBePerfect = week.attendedCount == week.countedCount && !Badges.hasLost(lost, in: thisWeek, at: now)
        var best: (goal: BadgeShelf.Goal, part: Double)?
        for var goal in shelf.stillToGet {
            if goal.kind == .perfectWeek, canBePerfect {
                goal.progress = .classes(done: week.attendedCount, of: week.countedCount + week.pendingCount + max(0, coming.thisWeek))
            }
            guard let (done, of) = goal.progress?.count, done >= closeFrom, done * 2 >= of else { continue }
            let part = Double(done) / Double(of)
            if part > best?.part ?? 0 { best = (goal, part) }
        }
        return best.map { .close($0.goal) }
    }
}

private extension BadgeShelf.Progress {
    var count: (done: Int, of: Int)? {
        switch self {
        case .classes(let done, let of), .inClass(_, let done, let of): return (done, of)
        case .nextMonth: return nil
        }
    }
}

extension BadgeShelf {
    /// The one badge I don't have and am closest to: the badges page shows only that one (decision D62). With no
    /// progress anywhere it's the first in the row. Nil: I have them all.
    public var closest: Goal? {
        var best: (goal: Goal, part: Double)?
        for goal in stillToGet {
            guard let (done, of) = goal.progress?.count, done > 0, of > 0 else { continue }
            let part = Double(done) / Double(of)
            if part > best?.part ?? 0 { best = (goal, part) }
        }
        return best?.goal ?? stillToGet.first
    }
}
