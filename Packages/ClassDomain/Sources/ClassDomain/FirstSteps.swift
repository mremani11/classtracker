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
    ///   - lastDays: the last day of term of every class. A term that hasn't started yet counts like any other.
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

/// The one thing an empty Home asks for (docs/PRODUCT.md, "Home"): add your classes, then invite your Crew, then
/// take the first photo. Never two at once.
public enum FirstStep: Sendable, Hashable {
    /// A class is on and has no photo yet. The Snap button is there, so this asks for nothing else.
    case classIsOn(label: String)
    /// `newTerm`: there were classes, their term is over.
    case addClasses(newTerm: Bool)
    case invite(crewID: String)
    /// Nothing to do until then.
    case nextClass(PlannedClass)
    /// Nothing is known to come up.
    case wait

    /// One of the Crews on screen.
    public struct Crew: Sendable, Hashable {
        public var id: String
        /// 1: just me. 0: a phone without a connection that never got the list, so nobody can say.
        public var memberCount: Int
        /// I sent the invite or copied the code, on this phone.
        public var isInviteSent: Bool

        public init(id: String, memberCount: Int, isInviteSent: Bool) {
            self.id = id
            self.memberCount = memberCount
            self.isInviteSent = isInviteSent
        }
    }

    /// - Parameters:
    ///   - classOn: the class the Snap button is up for.
    ///   - crews: those on screen (all of mine, or the one picked), all loaded.
    public static func decide(timetable: TimetableState, classOn: String?, crews: [Crew]) -> FirstStep {
        if let classOn { return .classIsOn(label: classOn) }
        if timetable.needsClasses { return .addClasses(newTerm: timetable == .over) }
        // With a friend in any of them there is someone to see the photo. An invite that's on its way is up to them.
        if crews.allSatisfy({ $0.memberCount == 1 }), let crew = crews.first(where: { !$0.isInviteSent }) {
            return .invite(crewID: crew.id)
        }
        if case .has(let next?) = timetable { return .nextClass(next) }
        return .wait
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
    ///   - coming: my classes that haven't got a summary yet, this week and this month.
    public static func badges(_ badges: [Badge], worn: [BadgeKind], memberID: String, sessions: [SessionSummary],
                              coming: (thisWeek: Int, thisMonth: Int), calendar: Calendar, at now: Date) -> BadgeEntry? {
        guard badges.isEmpty, worn.isEmpty else { return .mine }
        let shelf = BadgeShelf.build(badges: [], worn: [], memberID: memberID, sessions: sessions,
                                     comingThisMonth: coming.thisMonth, calendar: calendar, at: now)
        let week = Scoring.score(for: memberID, sessions: sessions, in: Scoring.weekInterval(containing: now, calendar: calendar), at: now)
        var best: (goal: BadgeShelf.Goal, part: Double)?
        for var goal in shelf.stillToGet {
            if goal.kind == .perfectWeek, week.attendedCount == week.countedCount {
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
