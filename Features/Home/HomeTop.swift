import SwiftUI
import ClassDomain
import ClassSync

/// What fills the top of Home. The first that applies: last week's recap until it was watched, a friend
/// who just passed me, the newest unseen photo, else the most-reacted photo of the day.
enum HomeTop {
    case loading
    case noCrew
    /// Of the Crew on screen: the others' last week isn't on this phone.
    case recap(RecapTurn.Card)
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
    static func decide(crews: [CrewLook], photos: [StoryPhoto], recap: RecapTurn.Card?, seen: Set<String>,
                       me: String?, now: Date, calendar: Calendar, preview: FakePreview.Home = .automatic) -> HomeTop {
        guard !crews.isEmpty else { return .noCrew }
        guard crews.contains(where: { $0.snapshot != nil }) else { return .loading }

        if let recap, crews.contains(where: { $0.id == recap.crewID }),
           preview == .recap || (preview == .automatic && now < recap.recap.interval.end.addingTimeInterval(recapStays)) {
            return .recap(recap)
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

        let counts = Dictionary(photos.map { ($0.id, CrewScreens.mostReactedCopy($0).count) }, uniquingKeysWith: { a, _ in a })
        guard let best = Stories.mostReacted(photos, reactions: counts, at: now, calendar: calendar) else {
            // One Crew has nothing, but another is still on its way: too early to say "no photos".
            return crews.allSatisfy { $0.snapshot != nil } ? .quiet : .loading
        }
        return .caughtUp(CrewScreens.mostReactedCopy(best.photo).photo, isToday: best.isToday)
    }

    /// Fake data, "Someone passes you": the friend right above me, as if they just got there.
    private static func madeUpOvertake(_ crew: CrewLook, me: String, now: Date) -> (overtake: Overtake, crew: CrewLook)? {
        guard let standing = crew.standing, let above = standing.neighbor, case .behind(let n)? = standing.gap else { return nil }
        return (Overtake(memberID: above.memberID, at: now, mine: standing.mine, theirs: above, classesAhead: n, id: previewID), crew)
    }
}

/// The big card at the top of Home: 452 pt of photo (or numbers, or last week's photos) with white text
/// on a dark film (`PhotoScrim`). The same in light and dark.
struct HomeTopCard<Art: View>: View {
    var kicker: String
    var trailing: String?
    var title: String
    var sub: String
    /// Me and someone else, over their pictures.
    var duel: HomeDuel?
    /// The photo's song, under the words.
    var song: SongRow?
    @ViewBuilder var art: Art

    @Environment(\.crewNamesBottom) private var namesBottom
    @Environment(\.dynamicTypeSize) private var textSize

    static var height: CGFloat { 452 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The Crew names above need this much room, also with a large text size.
            Color.clear.frame(height: max(108, namesBottom + 12))
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 6) {
                if let duel { duel.padding(.bottom, 8) }
                HStack(alignment: .firstTextBaseline) {
                    Text(kicker)
                    Spacer(minLength: 12)
                    if let trailing { Text(trailing) }
                }
                .font(.figtree(.footnote))
                .foregroundStyle(PhotoText.soft)
                BalancedText {
                    Text(title)
                        .titleFont(size: 29, relativeTo: .title)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(sub)
                    .font(.figtree(.footnote))
                    .foregroundStyle(PhotoText.soft)
                if let song {
                    song.padding(EdgeInsets(top: textSize.isAccessibilitySize ? 6 : 0, leading: -6, bottom: 0, trailing: -10))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, song == nil ? 18 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .photoScrim(.bottom, fade: 110)
        }
        .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
        .background {
            ZStack(alignment: .top) {
                Color(uiColor: UIColor(hex: 0x120D0A))
                art
                // Behind the clock and the Crew names.
                PhotoScrim(edge: .top, fade: 44, atEdge: 0.62).frame(height: max(56, namesBottom) + 44)
            }
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
    }
}

/// "89% You" and "100% Jo", each on their own half, as on the Board.
struct HomeDuel: View {
    var mine: String
    var theirs: String
    var name: String

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            side(mine, name: "You", tint: Theme.accent, alignment: .leading)
            Spacer(minLength: 0)
            side(theirs, name: name, tint: .white, alignment: .trailing)
        }
    }

    private func side(_ number: String, name: String, tint: Color, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(number).titleFont(size: 52, relativeTo: .largeTitle).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.3)
            Text(name).font(.figtree(.footnote, .semibold)).lineLimit(1)
        }
    }
}
