import Foundation

/// The line at the top of Home: what my classes are doing (decision D60).
public enum HomeMoment: Sendable, Hashable {
    /// In no Crew.
    case noCrew
    /// A class is on and has no photo of mine yet: Home is a camera.
    case classIsOn(label: String)
    /// A class is on and my photo is in.
    case photoIsIn(label: String, at: Date)
    /// Last week's recap waits.
    case weekIsOver(week: Int)
    /// I have no timetable, or everything in it is over.
    case needsClasses(newTerm: Bool)
    /// The timetable can't be read right now: never "no classes".
    case unreadable
    /// Everything planned for today is over.
    case dayIsDone(Day)
    /// - Parameter isFirst: nothing of mine has counted yet.
    case next(PlannedClass, isFirst: Bool)
    /// A timetable without a class coming up, as in a holiday.
    case nothingComing

    /// Today's classes, all over.
    public struct Day: Sendable, Hashable {
        public var went: Int
        public var classes: Int
        /// Those that still ask "Were you there?".
        public var unanswered: Int

        public init(went: Int, classes: Int, unanswered: Int) {
            self.went = went
            self.classes = classes
            self.unanswered = unanswered
        }
    }

    /// My photo of a class that is still going on.
    public struct Taken: Sendable, Hashable {
        public var label: String
        public var at: Date

        public init(label: String, at: Date) {
            self.label = label
            self.at = at
        }
    }

    /// - Parameters:
    ///   - classOn: the class that can be photographed now, when it has no photo.
    ///   - taken: my photo of the class that is on.
    ///   - recapWeek: the number of the week whose recap waits.
    ///   - day: today's classes, once they're all over; nil while one is still to come, or there was none.
    public static func decide(hasCrew: Bool, classOn: String?, taken: Taken?, recapWeek: Int?, timetable: TimetableState,
                              day: Day?, hasCounted: Bool) -> HomeMoment {
        if let classOn { return .classIsOn(label: classOn) }
        if let taken { return .photoIsIn(label: taken.label, at: taken.at) }
        guard hasCrew else { return .noCrew }
        if let recapWeek { return .weekIsOver(week: recapWeek) }
        if timetable.needsClasses { return .needsClasses(newTerm: timetable == .over) }
        if let day, day.classes > 0 { return .dayIsDone(day) }
        switch timetable {
        case .has(let next?): return .next(next, isFirst: !hasCounted)
        case .unknown: return .unreadable
        case .has(nil), .none, .over: return .nothingComing
        }
    }
}

/// What the one line at the bottom of Home is about. A question goes before news, and there is only ever one
/// question at a time: the next one comes once this one is answered.
public enum HomeSpot: Sendable, Hashable {
    /// The people on screen are made up.
    case examples
    /// A cancelled class to vote on.
    case vote
    /// A change to the bet waits for my OK.
    case bet
    /// A change to the season waits for my OK.
    case season
    case addClasses
    /// Location is on and can't work.
    case location
    case invite(crewID: String)
    /// Who was faster than me in the class that is on.
    case alreadyIn(memberIDs: [String])
    /// A badge earned with today's photo.
    case newBadge(BadgeKind)
    /// The next class, when the day or the week is over.
    case coming(PlannedClass)
    /// Where I stand, in words.
    case race
    case nothing

    /// What waits for an answer of mine.
    public struct Questions: Sendable, Hashable {
        public var vote: Bool
        public var bet: Bool
        public var season: Bool
        public var addClasses: Bool
        public var location: Bool

        public init(vote: Bool = false, bet: Bool = false, season: Bool = false, addClasses: Bool = false, location: Bool = false) {
            self.vote = vote
            self.bet = bet
            self.season = season
            self.addClasses = addClasses
            self.location = location
        }

        /// The Crew's own come first: others wait for my answer.
        public var first: HomeSpot? {
            if vote { return .vote }
            if bet { return .bet }
            if season { return .season }
            if addClasses { return .addClasses }
            if location { return .location }
            return nil
        }
    }

    /// - Parameters:
    ///   - frameAsks: the big frame has a button of its own ("Add my classes"): the line then asks for nothing else.
    ///   - invite: the Crew I'm alone in, when nobody was invited yet.
    ///   - next: my next class, when I have one.
    public static func decide(isExample: Bool, questions: Questions, moment: HomeMoment, frameAsks: Bool, invite: String?,
                              alreadyIn: [String], newBadge: BadgeKind?, next: PlannedClass?, race: Race) -> HomeSpot {
        if isExample { return .examples }
        var questions = questions
        if frameAsks { questions.addClasses = false }
        if let question = questions.first { return question }
        switch moment {
        case .classIsOn:
            // The camera is the next step: not a second one below it.
            if !alreadyIn.isEmpty { return .alreadyIn(memberIDs: alreadyIn) }
            return race.isAlone || !race.hasWords ? .nothing : .race
        case .photoIsIn:
            if let newBadge { return .newBadge(newBadge) }
        case .noCrew:
            return .nothing
        default:
            break
        }
        if frameAsks { return .nothing }
        if let invite { return .invite(crewID: invite) }
        switch moment {
        case .weekIsOver, .dayIsDone:
            if let next { return .coming(next) }
        default:
            break
        }
        return race.hasWords ? .race : .nothing
    }
}

/// Where I stand in a Crew this week, in words and without a number. Never mocking.
public enum Race: Sendable, Hashable {
    case ahead
    case behind(memberID: String)
    /// Nobody with a counted class is below me, and more than one is above.
    case last(nextUp: String)
    /// - Parameter others: how many more have the same percentage.
    case level(memberID: String, others: Int)
    case alone
    /// - Parameter anyone: somebody else has a counted class, only I don't.
    case notYet(anyone: Bool)
    /// Nobody can say (yet).
    case unknown

    /// - Parameter memberCount: 0 while nobody knows who is in the Crew.
    public static func decide(_ standing: CrewStanding?, board: [ScoreLine], memberCount: Int) -> Race {
        if memberCount == 1 { return .alone }
        guard memberCount > 1, let standing, let neighbor = standing.neighbor else { return .unknown }
        let others = board.filter { $0.memberID != standing.mine.memberID }
        guard standing.mine.countedCount > 0 else { return .notYet(anyone: others.contains { $0.countedCount > 0 }) }
        switch standing.gap {
        case .ahead: return .ahead
        case .level:
            return .level(memberID: neighbor.memberID,
                          others: others.filter { $0.memberID != neighbor.memberID && Standings.gap(standing.mine, $0) == .level }.count)
        case .behind:
            let counted = others.filter { $0.countedCount > 0 }
            let isLast = counted.count > 1 && counted.allSatisfy {
                if case .behind? = Standings.gap(standing.mine, $0) { return true } else { return false }
            }
            return isLast ? .last(nextUp: neighbor.memberID) : .behind(memberID: neighbor.memberID)
        case nil: return .unknown
        }
    }

    public var isAlone: Bool { self == .alone }
    public var hasWords: Bool { self != .unknown }

    /// "Right behind Jo in Lab Rats". Empty while nobody can say.
    public func words(crew: String, name: (String) -> String) -> String {
        switch self {
        case .ahead: return "You’re ahead in \(crew)"
        case .behind(let id): return "Right behind \(name(id)) in \(crew)"
        case .last(let id): return "\(name(id)) is the next to catch in \(crew)"
        case .level(let id, let others):
            return "Level with \(name(id))" + (others > 0 ? " and \(others) more" : "") + " in \(crew)"
        case .alone: return "\(crew) is just you so far"
        case .notYet(anyone: true): return "None of your classes count yet in \(crew)"
        case .notYet(anyone: false): return "Nobody has a class yet in \(crew)"
        case .unknown: return ""
        }
    }
}

/// What a Crew has for me that I haven't seen or answered: the dot on the name, and its line in the list.
public struct CrewNews: Sendable, Hashable {
    public var newPhotos: Int
    /// A vote, or a change to the bet or the season that waits for my OK.
    public var asksMe: Bool

    public init(newPhotos: Int, asksMe: Bool) {
        self.newPhotos = newPhotos
        self.asksMe = asksMe
    }

    public var isEmpty: Bool { newPhotos == 0 && !asksMe }

    /// "2 new photos". Of the Crew on screen the list only says that it is.
    public func words(isShown: Bool) -> String {
        if isShown { return "You’re here" }
        let photos = newPhotos == 0 ? nil : (newPhotos == 1 ? "1 new photo" : "\(newPhotos) new photos")
        switch (asksMe, photos) {
        case (true, let photos?): return "Has a question for you, \(photos)"
        case (true, nil): return "Has a question for you"
        case (false, let photos?): return photos
        case (false, nil): return "Nothing new"
        }
    }

    /// The dot means **another** Crew has something. What the one on screen has is on screen.
    public static func showsDot(_ news: [String: CrewNews], shown: String?) -> Bool {
        news.contains { $0.key != shown && !$0.value.isEmpty }
    }
}

/// Which Crew Home and the Board show. Always one: "All" is gone, and a Crew I left can't be shown.
public enum ShownCrew {
    public static func decide(saved: String?, mine: [String]) -> String? {
        if let saved, mine.contains(saved) { return saved }
        return mine.first
    }
}

/// The one line under the Crew's name on the Board.
public enum BoardNote: Sendable, Hashable {
    /// A change to the season waits for my OK. The bet's own is said on its paper.
    case seasonWaits
    /// They have the best percentage alone and went to every class, with at least `BoardNote.enough` of them.
    case perfect(memberID: String)
    /// The Crew's week can't be up to date.
    case late
    /// Nobody else is in this Crew yet.
    case alone
    case endsSunday

    /// So that one class on Monday isn't "hasn't missed one".
    public static let enough = 3

    public static func decide(seasonWaits: Bool, isLate: Bool, isAlone: Bool, board: [ScoreLine]) -> BoardNote {
        if seasonWaits { return .seasonWaits }
        if isLate { return .late }
        if isAlone { return .alone }
        let perfect = board.filter { $0.countedCount >= enough && $0.attendedCount == $0.countedCount }
        if perfect.count == 1, let one = perfect.first { return .perfect(memberID: one.memberID) }
        return .endsSunday
    }
}
