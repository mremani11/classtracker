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

    func memberName(_ id: String) -> String { snapshot?.member(id)?.displayName ?? "Someone" }

    /// The one next to me on the board.
    var neighborName: String { standing?.neighbor.map { memberName($0.memberID) } ?? "" }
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
        return social.crewChoices.map { look($0.groupID, name: $0.groupName, snapshot: snapshots[$0.groupID], me: me, seen: seen, now: now) }
    }

    static func crew(_ id: String?, now: Date) -> CrewLook? {
        guard let id, let choice = social.crewChoices.first(where: { $0.groupID == id }) else { return nil }
        return look(id, name: choice.groupName, snapshot: social.crewSnapshots[id], me: myID,
                    seen: SeenPhotosStore.shared.seen, now: now)
    }

    private static func look(_ id: String, name: String, snapshot: GroupSnapshot?, me: String?, seen: Set<String>,
                             now: Date) -> CrewLook {
        guard let snapshot else {
            return CrewLook(id: id, name: name, snapshot: nil, sessions: [], board: [], standing: nil, photos: [], unseen: 0)
        }
        var sessions = snapshot.summaries
        if social.isFake {
            let answers = ResolutionStore.shared.all()
            sessions = sessions.map { $0.memberID == me ? SessionAdapter.apply(answers[$0.id], to: $0) : $0 }
        }
        let board = Scoring.weeklyLeaderboard(memberIDs: snapshot.group.memberIDs, sessions: sessions, weekContaining: now,
                                              calendar: social.calendar, at: now)
        let photos = Stories.photos([(crewID: id, items: snapshot.feedItems(at: now, calendar: social.calendar))])
        return CrewLook(id: id, name: snapshot.group.name, snapshot: snapshot, sessions: sessions, board: board,
                        standing: me.flatMap { Standings.standing(of: $0, in: board) }, photos: photos,
                        unseen: Stories.unseen(photos, seen: seen, me: me).count)
    }

    /// The photos of these Crews together, each once, newest first.
    static func photos(_ crews: [CrewLook]) -> [StoryPhoto] {
        Stories.photos(crews.map { (crewID: $0.id, items: $0.photos.map(\.item)) })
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

    /// "BIO 201" for a photo.
    static func className(_ photo: StoryPhoto) -> String {
        social.photoCaption(memberID: photo.memberID, photoID: photo.photoID, sessionID: photo.sessionID, in: photo.crewID)
    }

    static func isVerified(_ photo: StoryPhoto) -> Bool {
        social.crewSnapshots[photo.crewID]?.hasVerifiedSeal(photo.item) ?? false
    }

    static func crewName(_ id: String) -> String {
        social.crewChoices.first { $0.groupID == id }?.groupName ?? "your Crew"
    }

    static func name(_ memberID: String) -> String { memberID == myID ? "You" : social.name(memberID) }

    /// My classes this week that haven't started, next first.
    static func upcoming(now: Date) -> [PlannedClass] {
        NotOnThisWeekStore.classes(in: Scoring.weekInterval(containing: now, calendar: social.calendar), now: now)
            .filter { $0.scheduledStart > now && !$0.notOnThisWeek }
    }
}

/// "Use fake data": which state of a screen to show, to look at the ones that depend on the day or on
/// luck (Me → Settings → Debug settings). Does nothing with real data.
enum FakePreview {
    static let homeKey = "debug.fakeHomeState"
    static let unsureKey = "debug.fakeUnsureClass"

    enum Home: String, CaseIterable, Identifiable {
        case automatic, newPhoto, caughtUp, passed, recap

        var id: String { rawValue }
        var title: String {
            switch self {
            case .automatic: return "As it comes"
            case .newPhoto: return "A new photo"
            case .caughtUp: return "All caught up"
            case .passed: return "Someone passes you"
            case .recap: return "Sunday recap"
            }
        }
    }

    static var home: Home {
        guard DataFlags.useFakeData else { return .automatic }
        return UserDefaults.standard.string(forKey: homeKey).flatMap(Home.init(rawValue:)) ?? .automatic
    }

    /// My latest finished class has no photo and no answer: "Were you there?".
    static var unsureClass: Bool { DataFlags.useFakeData && UserDefaults.standard.bool(forKey: unsureKey) }
}
