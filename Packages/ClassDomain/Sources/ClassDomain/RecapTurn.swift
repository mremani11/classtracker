import Foundation

/// Last week's recap, from "waiting on Home" to "watched". Pure.
///
/// Waiting and open are two things: it can wait on top of Home for days, and only while it's open (or
/// just about to be) do other full-screen moments stay away.
///
/// - It starts to wait once the week is over, its data is in (`RecapSettling`) and I haven't watched it.
/// - While nobody has opened it, it's replaced by every newer version, so Home names the same winner as
///   the Board.
/// - It makes place as soon as its week isn't the last finished one any more, or another Crew is on
///   screen (last week is only loaded for that one).
/// - Once open it's the recap screen's own business (`RecapStory.following`).
public struct RecapTurn: Sendable, Hashable {
    public struct Card: Sendable, Hashable {
        public var crewID: String
        public var recap: Recap

        public init(crewID: String, recap: Recap) {
            self.crewID = crewID
            self.recap = recap
        }

        func isSameWeek(as other: Card) -> Bool { crewID == other.crewID && recap.interval.start == other.recap.interval.start }
    }

    public struct Open: Sendable, Hashable {
        public var card: Card
        /// When it was asked for.
        var since: Date
        /// It's really on screen.
        public internal(set) var isUp = false
    }

    /// On top of Home.
    public private(set) var waiting: Card?
    /// Full screen.
    public private(set) var open: Open?

    public init() {}

    /// How long after its week the recap stays on Home, for when I didn't watch it: then the new week is what counts.
    public static func isOnHome(weekEnd: Date, at now: Date) -> Bool { now < weekEnd.addingTimeInterval(2 * 86_400) }

    /// What the phone knows now.
    /// - Parameters:
    ///   - crewID: the Crew on screen; nil: none.
    ///   - lastWeek: the last finished week.
    ///   - recap: that week in that Crew; nil: not loaded (yet).
    ///   - seen: the start of the latest week whose recap I watched in that Crew.
    ///   - isSettled: nothing newer is coming in. Only then can one start to wait.
    public mutating func update(crewID: String?, lastWeek: DateInterval, recap: Recap?, seen: Date?, isSettled: Bool) {
        if let card = waiting, card.crewID != crewID || card.recap.interval.start != lastWeek.start { waiting = nil }
        guard let crewID, let recap else { return }
        guard recap.hasActivity, seen.map({ $0 < lastWeek.start }) ?? true else {
            waiting = nil
            return
        }
        if waiting != nil || isSettled { waiting = Card(crewID: crewID, recap: recap) }
    }

    /// I tapped it.
    public mutating func open(_ card: Card, at now: Date) { open = Open(card: card, since: now) }

    /// It's on screen.
    public mutating func cameUp() { open?.isUp = true }

    /// It's gone from the screen. `watched`: I closed it myself; otherwise something more urgent did (the
    /// camera) and it goes on waiting. Returns what to remember as watched.
    public mutating func close(watched: Bool) -> Card? {
        guard let card = open?.card else { return nil }
        open = nil
        guard watched else { return nil }
        self.watched(card)
        return card
    }

    /// Watched somewhere else (at the end of Stories).
    public mutating func watched(_ card: Card) {
        if let w = waiting, w.isSameWeek(as: card) { waiting = nil }
    }

    /// Forgets one that was asked for and never came up, so it doesn't show up later out of nowhere. It
    /// still waits on Home.
    public mutating func giveUp(at now: Date) {
        if open != nil, !holdsTheScreen(at: now) { open = nil }
    }

    /// Whether other full-screen moments have to wait for it.
    public func holdsTheScreen(at now: Date) -> Bool {
        open.map { $0.isUp || ScreenTurn.isComingUp(since: $0.since, at: now) } ?? false
    }
}

/// One full-screen moment at a time. The camera is first: it closes whatever is open. What I open myself
/// (the recap, Stories) comes up at once. A new badge comes by itself, so it waits until there is nothing.
public struct ScreenTurn: Sendable, Hashable {
    /// The recap is open, or about to be.
    public var recap: Bool
    /// The same for the camera.
    public var camera: Bool
    public var stories: Bool
    /// Anything else over the tabs: a photo, a sheet, a question.
    public var other: Bool
    /// The question about alerts is open, or waits for its turn (`AlertsTurn`).
    public var question: Bool

    public init(recap: Bool = false, camera: Bool = false, stories: Bool = false, other: Bool = false, question: Bool = false) {
        self.recap = recap
        self.camera = camera
        self.stories = stories
        self.other = other
        self.question = question
    }

    public var isFreeForABadge: Bool { isFreeForTheQuestion && !question }
    public var isFreeForTheQuestion: Bool { !recap && !camera && !stories && !other }

    /// How long something may take to come up. If it isn't there by then it never will be (two things
    /// were asked for at the same moment), and nothing waits for it any longer.
    static let comingUp: TimeInterval = 3

    static func isComingUp(since asked: Date, at now: Date) -> Bool { (0..<comingUp).contains(now.timeIntervalSince(asked)) }
}

/// What may come up by itself in one opening of the app (from opening it until it goes to the background). Pure.
///
/// - Last week's recap goes first. As long as it waits on top of Home, or its data is still coming in, no badge comes up.
/// - After that at most one full screen that nobody asked for: the first new badge. A recap I watched was that one,
///   and so was the question about alerts.
/// - The next badge comes in the next opening (`BadgeShelf.NewOnes.later`). The small card for badges I had already
///   isn't a full screen, so it only waits for the recap.
public struct OpeningTurn: Sendable, Hashable {
    /// The recap or a new badge had the screen.
    public private(set) var hadItsFullScreen = false

    public init() {}

    /// The app was opened again.
    public mutating func openedAgain() { hadItsFullScreen = false }

    /// I watched the recap, answered the question about alerts, or closed a new badge. One that something else closed hasn't been seen.
    public mutating func sawAFullScreen() { hadItsFullScreen = true }

    /// How many new badges may come up full screen now; nil: the recap goes first, so not even the small card.
    public func newBadges(recapWaits: Bool) -> Int? {
        if recapWaits { return nil }
        return hadItsFullScreen ? 0 : 1
    }
}
