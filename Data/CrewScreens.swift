import Foundation
import ClassDomain
import ClassSync

/// One of my Crews as Home, Stories and the Board show it. Built from `SocialModel.crewSnapshots`, so
/// Crews that aren't on screen are there too, with this week only.
struct CrewLook: Identifiable {
    var id: String
    var name: String
    /// Nil until a real Crew has loaded.
    var snapshot: GroupSnapshot?
    /// The snapshot's classes, with my answers to "Were you there?" (fake Crews don't get those).
    var sessions: [SessionSummary]
    /// This week's board.
    var board: [LeaderboardEntry]
    var standing: CrewStanding?
    /// This week's photos, newest first.
    var photos: [StoryPhoto]
    var unseen: Int

    var memberIDs: [String] { snapshot?.group.memberIDs ?? [] }

    /// 0 while nobody can say: just joined and offline, the phone knows only me.
    var knownMemberCount: Int { snapshot?.knowsMembers == true ? memberIDs.count : 0 }

    func memberName(_ id: String) -> String { snapshot?.member(id)?.displayName ?? "Someone" }

    /// The one next to me on the board.
    var neighborName: String { standing?.neighbor.map { memberName($0.memberID) } ?? "" }

    /// Everyone with the same % as me, the one next to me first. Empty when nobody is level.
    var levelWith: [String] {
        guard let standing, standing.gap == .level, let neighbor = standing.neighbor else { return [] }
        let others = board.map(\.score).filter {
            $0.memberID != standing.mine.memberID && $0.memberID != neighbor.memberID && Standings.gap(standing.mine, $0) == .level
        }
        return [neighbor.memberID] + others.map(\.memberID)
    }

    /// Everyone's % on the board, by member.
    var percents: [String: String] { CrewCopy.percents(board.map(\.score)) }

    /// This one's, as everywhere else in the Crew.
    func percent(_ line: ScoreLine) -> String { percents[line.memberID] ?? CrewCopy.percent(line) }

    /// Where I stand: "11% behind Jo".
    var gapText: String { CrewCopy.short(standing, name: neighborName, levelWith: levelWith.count) }
}

/// Reads the models for the four tabs. Everything goes through observed properties, so a view that
/// calls these redraws when they change.
@MainActor
enum CrewScreens {
    private static var social: SocialModel { SocialModel.shared }

    /// Me, in any Crew. Known before the Crew on screen has loaded.
    static var myID: String? {
        if let id = social.me?.id { return id }
        return social.isFake ? SeedData.meID : (FirebaseBootstrap.isConfigured ? FirebaseIdentity.currentUID : nil)
    }

    static func crews(now: Date) -> [CrewLook] {
        let snapshots = social.crewSnapshots
        let me = myID
        let seen = SeenPhotosStore.shared.seen
        let answers = myAnswers
        return social.crewChoices.map {
            look($0.groupID, name: $0.groupName, snapshot: snapshots[$0.groupID], me: me, answers: answers, seen: seen, now: now)
        }
    }

    /// My answers to "Were you there?", which made-up Crews don't get.
    private static var myAnswers: [String: SessionResolution] { social.isFake ? ResolutionStore.shared.all() : [:] }

    static func crew(_ id: String?, now: Date) -> CrewLook? {
        guard let id, let choice = social.crewChoices.first(where: { $0.groupID == id }) else { return nil }
        return look(id, name: choice.groupName, snapshot: social.crewSnapshots[id], me: myID, answers: myAnswers,
                    seen: SeenPhotosStore.shared.seen, now: now)
    }

    /// What a Crew's board and photos are made from. A new comment or reaction isn't in it.
    private struct BoardKey: Equatable {
        var group: FriendGroup
        var summaries: [SessionSummary]
        var posts: [FeedItem]
        var me: String?
        var answers: [String: SessionResolution]
        var isFake: Bool
    }

    private struct Board {
        var sessions: [SessionSummary]
        var board: [LeaderboardEntry]
        var standing: CrewStanding?
        var photos: [StoryPhoto]
    }

    private static let boards = Memo<BoardKey, Board>()

    private static func look(_ id: String, name: String, snapshot: GroupSnapshot?, me: String?,
                             answers: [String: SessionResolution], seen: Set<String>, now: Date) -> CrewLook {
        guard let snapshot else {
            return CrewLook(id: id, name: name, snapshot: nil, sessions: [], board: [], standing: nil, photos: [], unseen: 0)
        }
        let calendar = social.calendar
        let key = BoardKey(group: snapshot.group, summaries: snapshot.summaries, posts: snapshot.posts, me: me, answers: answers,
                           isFake: social.isFake)
        let made = boards.value(id, key: key, now: now, until: {
            // A photo dated a little ahead (another phone's clock) comes in at its own time.
            snapshot.posts.reduce(Standings.goodUntil(snapshot.summaries, at: now, calendar: calendar)) {
                $1.createdAt > now ? min($0, $1.createdAt) : $0
            }
        }) {
            let sessions = answers.isEmpty ? snapshot.summaries
                : snapshot.summaries.map { $0.memberID == me ? SessionAdapter.apply(answers[$0.id], to: $0) : $0 }
            let board = Scoring.weeklyLeaderboard(memberIDs: snapshot.group.memberIDs, sessions: sessions, weekContaining: now,
                                                  calendar: calendar, at: now)
            return Board(sessions: sessions, board: board, standing: me.flatMap { Standings.standing(of: $0, in: board) },
                         photos: Stories.photos([(crewID: id, items: snapshot.feedItems(at: now, calendar: calendar))]))
        }
        return CrewLook(id: id, name: snapshot.group.name, snapshot: snapshot, sessions: made.sessions, board: made.board,
                        standing: made.standing, photos: made.photos, unseen: Stories.unseen(made.photos, seen: seen, me: me).count)
    }

    /// How many boards were worked out so far (for tests).
    static var boardsMade: Int { boards.made }

    /// The photos of these Crews together, each once, newest first.
    ///
    /// - Parameter all: every Crew of mine, when `crews` is the one picked: a photo then still knows the
    ///   other Crews it's in.
    static func photos(_ crews: [CrewLook], among all: [CrewLook] = []) -> [StoryPhoto] {
        func feeds(_ list: [CrewLook]) -> [(crewID: String, items: [FeedItem])] {
            list.map { (crewID: $0.id, items: $0.photos.map(\.item)) }
        }
        return Stories.photos(feeds(crews), copiesFrom: feeds(all))
    }

    /// The photo as it is now, in the Crew `crewID`: also in a Crew that has only just loaded. Nil when that
    /// Crew doesn't have it (any more), never another Crew's copy: what I write would go to that one.
    static func current(_ photo: StoryPhoto, in crewID: String, now: Date = .now) -> StoryPhoto? {
        let live = photos(crews(now: now)).first { $0.id == photo.id }
        return live?.shown(in: crewID) ?? photo.shown(in: crewID)
    }

    /// The posts each Crew has right now, for `StoryPhoto.kept(in:)`. A Crew that hasn't loaded isn't in it.
    static var postIDs: [String: Set<String>] { social.crewSnapshots.mapValues { Set($0.posts.map(\.id)) } }

    /// The Crews that have the photo, in the order of the names on Home.
    static func crewsWith(_ photo: StoryPhoto) -> [CrewMembership] {
        social.crewChoices.filter { crew in photo.copies.contains { $0.crewID == crew.groupID } }
    }

    /// The live state of a photo: its reactions and comments. Nil when it's no longer in the Crew's week.
    static func entry(_ photo: StoryPhoto) -> FeedEntry? {
        guard let snapshot = social.crewSnapshots[photo.crewID],
              let item = snapshot.posts.first(where: { $0.id == photo.item.id }) else { return nil }
        return Feed.entries(items: [item], reactions: snapshot.reactions, comments: snapshot.comments).first
    }

    /// Whether that Crew's reactions and comments are here (else "no comments" would be a lie).
    static func conversationsLoaded(_ crewID: String) -> Bool {
        social.crewSnapshots[crewID]?.loaded.contains(.conversations) ?? false
    }

    /// "BIO 201" for a photo. Nil while nobody knows: a friend's phone sends the class only once it's over.
    static func className(_ photo: StoryPhoto) -> String? {
        photo.copies.lazy.compactMap { copy -> String? in
            guard case .photo(let photoID, let sessionID, _) = copy.item.kind else { return nil }
            return social.photoClass(memberID: photo.memberID, photoID: photoID, sessionID: sessionID, in: copy.crewID)
        }.first
    }

    /// What a photo is called when it's drawn or can't be loaded.
    static func label(_ photo: StoryPhoto) -> String { className(photo) ?? "In class" }

    /// "Jo in BIO 201", or "Jo, in class".
    static func place(_ photo: StoryPhoto) -> String { CrewCopy.place(name(photo.memberID), course: className(photo)) }

    static func isVerified(_ photo: StoryPhoto) -> Bool {
        photo.isVerified(session: photo.copies.lazy.compactMap { social.crewSnapshots[$0.crewID]?.session(for: $0.item) }.first)
    }

    /// Reactions on it in the Crew that reacted most, with that Crew's copy.
    static func mostReactedCopy(_ photo: StoryPhoto) -> (photo: StoryPhoto, count: Int) {
        photo.copies.compactMap { photo.shown(in: $0.crewID) }
            .map { copy in (photo: copy, count: entry(copy)?.reactions.reduce(0) { $0 + $1.count } ?? 0) }
            .reduce((photo: photo, count: 0)) { $1.count > $0.count ? $1 : $0 }
    }

    static func crewName(_ id: String) -> String {
        social.crewChoices.first { $0.groupID == id }?.groupName ?? "your Crew"
    }

    static func name(_ memberID: String) -> String { memberID == myID ? "You" : social.name(memberID) }

    /// My classes this week that haven't started and will be on, next first.
    static func upcoming(now: Date) -> [PlannedClass] {
        let cancelled = myCancelledClasses
        return NotOnThisWeekStore.classes(in: Scoring.weekInterval(containing: now, calendar: social.calendar), now: now)
            .filter { $0.scheduledStart > now && !$0.notOnThisWeek && !cancelled.contains($0.id) }
    }

    /// Classes I said are cancelled, in the Crew on screen (whose votes my week follows too), unless it was
    /// voted down.
    static var myCancelledClasses: Set<String> {
        guard let snapshot = social.snapshot, let me = myID else { return [] }
        return Set(snapshot.cancellations
            .filter { $0.posterID == me && snapshot.cancellationStatus($0, at: .now).excludesSession }
            .map(\.sessionID))
    }

    /// "ECON at 13:00 ties it": what my next class does about the person ahead of me, else nil.
    static func nextClassNote(_ mine: ScoreLine, _ theirs: ScoreLine, now: Date) -> (label: String, when: String, does: Standings.NextClass)? {
        guard let does = Standings.nextClass(for: mine, against: theirs), let next = upcoming(now: now).first else { return nil }
        return (next.classLabel, CrewCopy.when(next.scheduledStart, now: now, calendar: .current), does)
    }
}

/// "Use fake data": which state of a screen to show, to look at the ones that depend on the day or on
/// luck (Me → Settings → Debug settings). Does nothing with real data.
enum FakePreview {
    static let homeKey = "debug.fakeHomeState"
    static let unsureKey = "debug.fakeUnsureClass"
    static let oldClassKey = "debug.fakeClassWithoutResult"
    static let whitePhotosKey = "debug.fakeWhitePhotos"
    static let semesterOverKey = "debug.fakeSemesterOver"
    static let friendAwayKey = "debug.fakeFriendAway"
    static let unansweredKey = "debug.fakeUnansweredClasses"

    enum Home: String, CaseIterable, Identifiable {
        case automatic, newPhoto, caughtUp, passed, recap
        /// The first day (`FirstDay`): alone without classes, alone with classes, and with friends but no photo.
        case firstClasses, firstInvite, firstPhoto

        var id: String { rawValue }
        var title: String {
            switch self {
            case .automatic: return "As it comes"
            case .newPhoto: return "A new photo"
            case .caughtUp: return "All caught up"
            case .passed: return "Someone passes you"
            case .recap: return "Sunday recap"
            case .firstClasses: return "First day: no classes"
            case .firstInvite: return "First day: nobody else"
            case .firstPhoto: return "First day: no photos"
            }
        }
    }

    static var home: Home {
        guard DataFlags.useFakeData else { return .automatic }
        return UserDefaults.standard.string(forKey: homeKey).flatMap(Home.init(rawValue:)) ?? .automatic
    }

    /// My latest finished class has no photo and no answer: "Were you there?".
    static var unsureClass: Bool { DataFlags.useFakeData && UserDefaults.standard.bool(forKey: unsureKey) }

    /// My first class of the week is from before the timetable was added: it has no result.
    static var classWithoutResult: Bool { DataFlags.useFakeData && UserDefaults.standard.bool(forKey: oldClassKey) }

    /// A whole made-up semester has just ended: every fake Crew has its yearbook.
    static var semesterOver: Bool { DataFlags.useFakeData && UserDefaults.standard.bool(forKey: semesterOverKey) }

    /// Casey's app hasn't run for 40 days (`SeedData.Output.withFriendAway`).
    static var friendAway: Bool { DataFlags.useFakeData && UserDefaults.standard.bool(forKey: friendAwayKey) }

    /// My misses of more than a day ago came by themselves (no photo, no answer), and location saw a bit of each.
    static func unanswered(_ s: SessionSummary, now: Date) -> SessionSummary {
        guard DataFlags.useFakeData, UserDefaults.standard.bool(forKey: unansweredKey), now >= s.unverifiedDeadline,
              s.status == .missed || s.status == .unverified && !s.isResolved && !s.isCancelled && !s.notOnThisWeek
        else { return s }
        var s = s
        s.status = .unverified
        s.minutesPresent = min(12, s.scheduledMinutes / 4)
        return s
    }

    /// Every made-up photo is pure white: the hardest one to read text on.
    static var whitePhotos: Bool { DataFlags.useFakeData && UserDefaults.standard.bool(forKey: whitePhotosKey) }
}
