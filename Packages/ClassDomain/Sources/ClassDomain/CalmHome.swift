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
    /// - Parameter isFirst: nothing of mine has counted yet. Never while nobody can say.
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

        /// Today, once every class of it is over; nil before that and on a day without classes. One that was off
        /// or has no result isn't in it.
        public init?(finished today: [CalendarClass]) {
            guard !today.contains(where: { $0.mark == .upcoming }) else { return nil }
            func count(_ marks: ClassMark...) -> Int { today.filter { marks.contains($0.mark) }.count }
            let went = count(.photo, .went), unsure = count(.unsure), missed = count(.missed)
            guard went + unsure + missed > 0 else { return nil }
            self.init(went: went, classes: went + unsure + missed, unanswered: unsure)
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
    ///   - hasCounted: whether a class of mine ever counted; nil while the results load.
    public static func decide(hasCrew: Bool, classOn: String?, taken: Taken?, recapWeek: Int?, timetable: TimetableState,
                              day: Day?, hasCounted: Bool?) -> HomeMoment {
        if let classOn { return .classIsOn(label: classOn) }
        if let taken { return .photoIsIn(label: taken.label, at: taken.at) }
        guard hasCrew else { return .noCrew }
        if let recapWeek { return .weekIsOver(week: recapWeek) }
        if timetable.needsClasses { return .needsClasses(newTerm: timetable == .over) }
        if let day, day.classes > 0 { return .dayIsDone(day) }
        switch timetable {
        case .has(let next?): return .next(next, isFirst: hasCounted == false)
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
    /// The app stops opening soon, and no notification can say so.
    case signing
    case addClasses
    /// Location is on and can't work.
    case location
    case invite(crewID: String)
    /// Who was faster than me in the class that is on.
    case alreadyIn(memberIDs: [String])
    /// A badge earned with today's photo.
    case newBadge(BadgeKind)
    /// A new bet or season that everyone agreed.
    case news(HomeNews)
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
        public var signing: Bool
        public var addClasses: Bool
        public var location: Bool

        public init(vote: Bool = false, bet: Bool = false, season: Bool = false, signing: Bool = false, addClasses: Bool = false,
                    location: Bool = false) {
            self.vote = vote
            self.bet = bet
            self.season = season
            self.signing = signing
            self.addClasses = addClasses
            self.location = location
        }

        /// The Crew's own come first: others wait for my answer.
        public var first: HomeSpot? {
            if vote { return .vote }
            if bet { return .bet }
            if season { return .season }
            if signing { return .signing }
            if addClasses { return .addClasses }
            if location { return .location }
            return nil
        }
    }

    /// - Parameters:
    ///   - frameAsks: the big frame has a button of its own ("Add my classes"): the line then asks for nothing else.
    ///   - invite: the Crew I'm alone in, when nobody was invited yet.
    ///   - news: of the Crew on screen.
    ///   - next: my next class, when I have one.
    public static func decide(isExample: Bool, questions: Questions, moment: HomeMoment, frameAsks: Bool, invite: String?,
                              alreadyIn: [String], newBadge: BadgeKind?, news: HomeNews? = nil, next: PlannedClass?, race: Race) -> HomeSpot {
        if isExample { return .examples }
        var questions = questions
        if frameAsks { questions.addClasses = false }
        if let question = questions.first { return question }
        switch moment {
        case .classIsOn:
            // The camera is the next step: not a second one below it.
            if !alreadyIn.isEmpty { return .alreadyIn(memberIDs: alreadyIn) }
            if let news { return .news(news) }
            return race.isAlone || !race.hasWords ? .nothing : .race
        case .photoIsIn:
            if let newBadge { return .newBadge(newBadge) }
        case .noCrew:
            return .nothing
        default:
            break
        }
        // News asks for nothing, so it can stand under the button in the frame. The invite can't.
        if let invite, !frameAsks { return .invite(crewID: invite) }
        if let news { return .news(news) }
        if frameAsks { return .nothing }
        switch moment {
        case .weekIsOver, .dayIsDone:
            if let next { return .coming(next) }
        default:
            break
        }
        return race.hasWords ? .race : .nothing
    }

    /// The Crew to invite somebody to: I'm alone in it and haven't sent the invite.
    ///
    /// - Parameter memberCount: 0 while nobody knows who is in it. Then nobody can say that I'm alone.
    public static func invite(crewID: String?, memberCount: Int, isInvited: Bool) -> String? {
        memberCount == 1 && !isInvited ? crewID : nil
    }

    /// The latest badge earned since a class could be photographed.
    public static func newBadge(_ badges: [Badge], since start: Date) -> BadgeKind? {
        badges.filter { $0.earnedAt >= start }.max { $0.earnedAt < $1.earnedAt }?.kind
    }

    /// Who is already in the class that is on, the first one first: friends with a photo of it.
    ///
    /// Everybody has their own timetable, so it's the same class when it has the same name (whatever the capitals
    /// and spaces) and is on at the same time. A photo that doesn't say its class counts when it was taken during
    /// the class itself.
    ///
    /// - Parameter sessions: the Crew's.
    public static func alreadyIn(_ photos: [StoryPhoto], sessions: [SessionSummary], label: String, start: Date, end: Date,
                                 me: String?) -> [String] {
        func plain(_ name: String) -> String { name.lowercased().filter { !$0.isWhitespace } }
        var ids: [String] = []
        for photo in photos.sorted(by: { $0.createdAt < $1.createdAt }) where photo.memberID != me && !ids.contains(photo.memberID) {
            let session = photo.sessionID.flatMap { id in sessions.first { $0.id == id && $0.memberID == photo.memberID } }
            let isIn = session.map { plain($0.classLabel) == plain(label) && $0.scheduledStart < end && start < $0.scheduledEnd }
                ?? (start <= photo.createdAt && photo.createdAt <= end)
            if isIn { ids.append(photo.memberID) }
        }
        return ids
    }
}

/// A change everyone in the Crew agreed to, told on Home during the week it was agreed in, like in the feed.
public enum HomeNews: Sendable, Hashable {
    /// - Parameter from: when it starts, while that is still to come.
    case bet(from: Date?)
    case season(from: Date?)

    /// The latest one.
    public static func latest(_ proposals: [SettingProposal], at now: Date, calendar: Calendar) -> HomeNews? {
        for item in Feed.items(posts: [], cancellations: [], proposals: proposals, at: now, calendar: calendar) {
            func from(_ id: String) -> Date? {
                proposals.first { $0.id == id }?.effectiveFrom.flatMap { $0 > now ? $0 : nil }
            }
            switch item.kind {
            case .agreementChanged(let id): return .bet(from: from(id))
            case .seasonChanged(let id): return .season(from: from(id))
            case .photo, .cancellation, .unknown: continue
            }
        }
        return nil
    }
}

/// Where my photo is, seen from the Crew on screen.
public enum PhotoPlace: Sendable, Hashable {
    /// The Crew on screen has it.
    case here
    /// It waits for a connection.
    case onItsWay(crewIDs: [String])
    /// Other Crews have it, this one doesn't. False `notHere`: this one hasn't loaded, so nobody can say.
    case elsewhere(crewIDs: [String], notHere: Bool)
    /// No Crew gets it.
    case onlyMine

    /// - Parameters:
    ///   - having: the Crews that have it or will, in my order.
    ///   - waiting: those that will: the photo is still on this phone.
    ///   - isShownLoaded: false while the Crew on screen may have it without this phone knowing.
    ///   - isSending: it's being posted right now, whoever gets it.
    public static func decide(shown: String?, having: [String], waiting: Set<String>, isShownLoaded: Bool = true,
                              isSending: Bool = false) -> PhotoPlace {
        if let shown, having.contains(shown) { return waiting.contains(shown) ? .onItsWay(crewIDs: [shown]) : .here }
        let arrived = having.filter { !waiting.contains($0) }
        if !arrived.isEmpty { return .elsewhere(crewIDs: arrived, notHere: shown != nil && isShownLoaded) }
        return having.isEmpty && !isSending ? .onlyMine : .onItsWay(crewIDs: having)
    }

    /// - Parameter shown: the name of the Crew on screen.
    public func words(shown: String, name: (String) -> String) -> String {
        switch self {
        case .here: return "Sent to \(shown)"
        case .onItsWay(let ids) where ids.isEmpty: return "On its way"
        case .onItsWay(let ids): return "On its way to \(CancellationPosting.list(ids.map(name)))"
        case .elsewhere(let ids, let notHere):
            return "Sent to \(CancellationPosting.list(ids.map(name)))" + (notHere ? ", not to \(shown)" : "")
        case .onlyMine: return "Saved on this iPhone"
        }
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
    /// False: this phone hasn't loaded the Crew's bet and season, so a question there may be missing here.
    public var knowsQuestions: Bool
    /// Last week's recap, which I haven't watched. Home only has the one of the Crew on screen.
    public var recapWaits: Bool

    public init(newPhotos: Int, asksMe: Bool, knowsQuestions: Bool = true, recapWaits: Bool = false) {
        self.newPhotos = newPhotos
        self.asksMe = asksMe
        self.knowsQuestions = knowsQuestions
        self.recapWaits = recapWaits
    }

    public var isEmpty: Bool { newPhotos == 0 && !asksMe && !recapWaits }

    /// Whether a Crew that isn't on screen has a recap for me. This phone only loads this week of it, so this goes by
    /// what I know myself: a class of mine that counted last week, while I was in that Crew, makes a recap. When only
    /// the others had classes it can't be known here.
    /// - Parameters:
    ///   - mine: my own classes.
    ///   - joinedAt: when I joined that Crew; nil: not known, as for somebody who was always there.
    ///   - watched: the start of the latest week whose recap I watched there.
    public static func recapWaits(lastWeek: DateInterval, mine: [SessionSummary], joinedAt: Date?, watched: Date?, at now: Date) -> Bool {
        guard RecapTurn.isOnHome(weekEnd: lastWeek.end, at: now), watched.map({ $0 < lastWeek.start }) ?? true else { return false }
        let since = max(joinedAt ?? .distantPast, lastWeek.start)
        return mine.contains { since <= $0.scheduledStart && $0.scheduledStart < lastWeek.end && $0.scoringState(at: now).isCounted }
    }

    /// "Last week’s recap, 2 new photos". Of the Crew on screen the list only says that it is.
    public func words(isShown: Bool) -> String {
        if isShown { return "You’re here" }
        if isEmpty { return knowsQuestions ? "Nothing new" : "No new photos" }
        var words: [String] = []
        if asksMe { words.append("Has a question for you") }
        if recapWaits { words.append(asksMe ? "last week’s recap" : "Last week’s recap") }
        if newPhotos > 0 { words.append(newPhotos == 1 ? "1 new photo" : "\(newPhotos) new photos") }
        return words.joined(separator: ", ")
    }

    /// The dot means **another** Crew has something. What the one on screen has is on screen.
    public static func showsDot(_ news: [String: CrewNews], shown: String?) -> Bool {
        news.contains { $0.key != shown && !$0.value.isEmpty }
    }
}

/// The button in the corner of Home's frame that opens the photos of the Crew on screen. Photos have no tab, so
/// Home has a way to them whenever there are any; this one is only there when nothing else on it is. Also when this Crew has none but
/// another one has something to offer (`Stories.nextCrew`, D65): a photo of mine that only the other got is found there.
public enum HomePhotosButton: Sendable, Hashable {
    /// How many of my friends' photos I haven't seen.
    case new(Int)
    /// Seen, or only mine, or none here but some in another Crew.
    case photos

    /// What the frame opens.
    public enum Frame: Sendable, Hashable {
        /// A friend's photo: the way to all of them.
        case friends
        /// A photo of mine in this Crew. Mine come last, so what's new wouldn't be found from there.
        case mine
        /// The camera, the recap, or nothing.
        case other
    }

    /// - Parameters:
    ///   - photos: how many the Crew has this week, mine too. Nil: it hasn't loaded, which is never "none".
    ///   - lineOpensThem: "Jo and Priya are already in" is under the frame.
    ///   - offersAnother: opened without a photo, they would offer another Crew.
    public static func decide(photos: Int?, new: Int, frame: Frame, lineOpensThem: Bool, offersAnother: Bool) -> HomePhotosButton? {
        guard let photos, frame != .friends, !lineOpensThem else { return nil }
        guard photos > 0 else { return offersAnother ? .photos : nil }
        if new > 0 { return .new(new) }
        return frame == .mine ? nil : .photos
    }
}

/// Which Crew Home and the Board show. Always one: "All" is gone, and a Crew I left can't be shown.
public enum ShownCrew {
    public static func decide(saved: String?, mine: [String]) -> String? {
        if let saved, mine.contains(saved) { return saved }
        return mine.first
    }
}

extension GroupSettings {
    /// The bet on the Board's note: the one in force, or without one the latest that is agreed and still to start.
    public func betOnTheNote() -> Bet.Paper? {
        if !agreement.text.isEmpty { return Bet.Paper(text: agreement.text, isComing: false, otherText: nil, changesOn: nil) }
        guard let coming = Bet.comingAgreement(self), !coming.text.isEmpty else { return nil }
        return Bet.Paper(text: coming.text, isComing: true, otherText: nil, changesOn: coming.from)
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
