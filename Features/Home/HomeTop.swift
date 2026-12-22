import SwiftUI
import ClassDomain
import ClassSync

/// What fills the top of Home. The first that applies: last week's recap until it was watched, a friend
/// who just passed me, the newest unseen photo, else the most-reacted photo of the day.
enum HomeTop {
    case loading
    case noCrew
    case recap(Recap, crewID: String)
    case passed(Overtake, crew: CrewLook)
    /// Newest first; swipe goes through them.
    case unseen([StoryPhoto])
    case caughtUp(StoryPhoto, isToday: Bool)
    /// Nobody has posted this week.
    case quiet

    /// Last week's recap leaves the top of Home after this long, watched or not (it stays at the end of
    /// Stories): by Wednesday the new week is what counts.
    static let recapStays: TimeInterval = 2 * 86_400

    /// The id of a made-up overtake (`FakePreview`): it's never "seen".
    static let previewID = "preview"

    /// - Parameters:
    ///   - crews: the Crews shown (all of them, or the one picked).
    ///   - recap: last week's recap if it's still to be watched.
    @MainActor
    static func decide(crews: [CrewLook], photos: [StoryPhoto], recap: (recap: Recap, crewID: String)?, seen: Set<String>,
                       me: String?, now: Date, calendar: Calendar, preview: FakePreview.Home = .automatic) -> HomeTop {
        guard !crews.isEmpty else { return .noCrew }
        guard crews.contains(where: { $0.snapshot != nil }) else { return .loading }

        if let recap, crews.contains(where: { $0.id == recap.crewID }),
           preview == .recap || (preview == .automatic && now < recap.recap.interval.end.addingTimeInterval(recapStays)) {
            return .recap(recap.recap, crewID: recap.crewID)
        }
        if let me, preview == .automatic || preview == .passed {
            let week = Scoring.weekInterval(containing: now, calendar: calendar)
            let news = crews.compactMap { crew -> (overtake: Overtake, crew: CrewLook)? in
                guard let o = Standings.overtake(of: me, memberIDs: crew.memberIDs, sessions: crew.sessions, in: week, at: now),
                      !seen.contains(o.id) || preview == .passed else { return nil }
                return (o, crew)
            }
            if let latest = news.max(by: { $0.overtake.at < $1.overtake.at }) {
                return .passed(latest.overtake, crew: latest.crew)
            }
            if preview == .passed, let made = crews.lazy.compactMap({ madeUpOvertake($0, me: me, now: now) }).first {
                return .passed(made.overtake, crew: made.crew)
            }
        }
        let unseen = preview == .caughtUp ? [] : Stories.unseen(photos, seen: seen, me: me)
        if !unseen.isEmpty { return .unseen(unseen) }

        let counts = Dictionary(photos.compactMap { photo in
            CrewScreens.entry(photo).map { (photo.id, $0.reactions.reduce(0) { $0 + $1.count }) }
        }, uniquingKeysWith: { a, _ in a })
        guard let best = Stories.mostReacted(photos, reactions: counts, at: now, calendar: calendar) else { return .quiet }
        return .caughtUp(best.photo, isToday: best.isToday)
    }

    /// Fake data, "Someone passes you": the friend right above me, as if they just got there.
    private static func madeUpOvertake(_ crew: CrewLook, me: String, now: Date) -> (overtake: Overtake, crew: CrewLook)? {
        guard let standing = crew.standing, let above = standing.neighbor, case .behind(let n)? = standing.gap else { return nil }
        return (Overtake(memberID: above.memberID, at: now, mine: standing.mine, theirs: above, classesAhead: n, id: previewID), crew)
    }
}

/// The big card at the top of Home: 452 pt of photo (or numbers, or last week's photos) with white text
/// on a dark gradient. The same in light and dark.
struct HomeTopCard<Art: View>: View {
    var kicker: String
    var trailing: String?
    var title: String
    var sub: String
    @ViewBuilder var art: Art

    static var height: CGFloat { 452 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The crew names above need this much room, also with a large text size.
            Color.clear.frame(height: 108)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline) {
                Text(kicker)
                Spacer(minLength: 12)
                if let trailing { Text(trailing) }
            }
            .font(.figtree(.footnote))
            .foregroundStyle(.white.opacity(0.85))
            BalancedText {
                Text(title)
                    .titleFont(size: 29, relativeTo: .title)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(sub)
                .font(.figtree(.footnote))
                .foregroundStyle(.white.opacity(0.85))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
        .background {
            ZStack {
                Color(uiColor: UIColor(hex: 0x120D0A))
                art
                LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.3),
                                       .init(color: .clear, location: 0.42), .init(color: .black.opacity(0.78), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
    }
}
