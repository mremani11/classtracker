import SwiftUI
import ClassDomain
import ClassSync

/// The Crew's name, as at the top of Home and of the Board. Tapping it opens the list of my Crews, the only place
/// where the Crew is changed (decision D60). A dot means another Crew has something new.
struct CrewNameButton<Name: View>: View {
    var crew: String
    var hasNews: Bool
    var action: () -> Void
    @ViewBuilder var name: Name

    var body: some View {
        Button(action: action) { name.contentShape(Rectangle()) }
            .buttonStyle(.pressable)
            .accessibilityLabel(crew + (hasNews ? ". Another Crew has something new" : ""))
            .accessibilityHint("Opens the list of your Crews")
            .accessibilityIdentifier("crews.switcher")
    }
}

/// The small orange dot on a name.
struct NewsDot: View {
    var body: some View { Circle().fill(Theme.accent).frame(width: 8, height: 8).accessibilityHidden(true) }
}

@MainActor
extension CrewLook {
    /// What this Crew has for me: new photos, last week's recap, and a question that waits for my answer. A Crew whose bet
    /// and season were never opened on this phone says nothing about those (`GroupSnapshot.loaded`).
    func news(now: Date) -> CrewNews {
        let me = CrewScreens.myID
        let knowsBet = snapshot?.loaded.contains(.bet) == true
        let bet = knowsBet && snapshot?.isWaiting(.agreement, for: me, at: now) == true
        return CrewNews(newPhotos: FakePreview.home == .caughtUp ? 0 : unseen,
                        asksMe: !VoteCard.waiting(in: self, now: now).isEmpty || bet || SeasonChange.waitsForMe(snapshot, now: now),
                        knowsQuestions: knowsBet, recapWaits: recapWaits(now: now))
    }
}

@MainActor
private extension CrewLook {
    func recapWaits(now: Date) -> Bool {
        let social = SocialModel.shared
        // Made-up Crews only in the state that shows it.
        if social.isFake { return FakePreview.home == .recap }
        guard let me = CrewScreens.myID, snapshot != nil else { return false }
        return CrewNews.recapWaits(lastWeek: Recaps.lastFinishedWeek(before: now, calendar: social.calendar),
                                   mine: Array(AppDataModel.shared.mySessions.values), joinedAt: snapshot?.member(me)?.joinedAt,
                                   watched: RecapCenter.shared.lastWatched(crewID: id), at: now)
    }
}

@MainActor
enum CrewNewsDot {
    /// Whether the name of the Crew on screen has the dot.
    static func isShown(_ crews: [CrewLook], shown: String?, now: Date) -> Bool {
        CrewNews.showsDot(Dictionary(crews.map { ($0.id, $0.news(now: now)) }, uniquingKeysWith: { a, _ in a }), shown: shown)
    }
}

/// My Crews, from the bottom: the same list on Home and on the Board. Picking one changes both.
struct CrewListSheet: View {
    var crews: [CrewLook]
    var shown: String?
    var now: Date
    var pick: (String) -> Void
    /// "Start or join a Crew".
    var join: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your Crews")
                .titleFont(size: 26, relativeTo: .title2)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 24)
                .padding(.top, 30)
                .padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(crews) { row($0) }
                    Button("Start or join a Crew") {
                        dismiss()
                        join()
                    }
                    .buttonStyle(PillButtonStyle(fill: Theme.raised, text: Theme.ink, height: 52))
                    .accessibilityIdentifier("crews.join")
                    .padding(.horizontal, 8)
                    .padding(.top, 14)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents(crews.count > 4 ? [.large] : [.medium, .large])
        .presentationCornerRadius(34)
        .presentationBackground(Theme.bar)
        .presentationDragIndicator(.visible)
    }

    private func row(_ crew: CrewLook) -> some View {
        let on = crew.id == shown
        let news = crew.news(now: now)
        let words = crew.snapshot == nil && !on ? "Loading…" : news.words(isShown: on)
        return Button {
            pick(crew.id)
            dismiss()
        } label: {
            HStack(spacing: 14) {
                TwoFaces(ids: crew.memberIDs.filter { $0 != CrewScreens.myID }, name: crew.memberName)
                VStack(alignment: .leading, spacing: 1) {
                    Text(crew.name).font(.figtree(size: 18, .semibold, relativeTo: .headline)).foregroundStyle(Theme.ink)
                    HStack(spacing: 6) {
                        if !on, !news.isEmpty { NewsDot() }
                        Text(words).font(.figtree(.subheadline)).foregroundStyle(Theme.inkSoft)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if on {
                    Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accentLine)
                } else {
                    SVGIcon.chevronRight.stroked(size: 18, lineWidth: 2.2).foregroundStyle(Theme.inkMute)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(on ? Theme.raised : Color.clear, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(crew.name). \(words)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("crews.pick.\(crew.name)")
    }
}

/// Up to two people, one half over the other. Alone in a Crew: me.
struct TwoFaces: View {
    var ids: [String]
    var name: (String) -> String
    var size: CGFloat = 40

    var body: some View {
        HStack(spacing: -size * 0.3) {
            if ids.isEmpty {
                MyAvatar(size: size)
            } else {
                ForEach(Array(ids.prefix(2).enumerated()), id: \.element) { i, id in
                    MemberAvatar(memberID: id, name: name(id), size: size).zIndex(Double(-i))
                }
            }
        }
        .frame(width: size * 1.7, alignment: .leading)
        .accessibilityHidden(true)
    }
}

extension Array where Element: Hashable {
    /// Without repeats, in the same order.
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
