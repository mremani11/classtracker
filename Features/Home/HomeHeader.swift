import SwiftUI
import ClassDomain
import ClassSync

/// The top of Home in each of its states (`HomeTop`).
struct HomeHeader: View {
    var top: HomeTop
    var crews: [CrewLook]
    /// The Crew picked by name; nil: All.
    var picked: CrewLook?
    var now: Date
    var openRecap: (RecapTurn.Card) -> Void
    var join: () -> Void

    /// Which unseen photo is up (swiping goes through them).
    @State private var index = 0
    /// The song of the photo on top. It only plays when I tap it.
    @State private var clip = ClipControl()
    @ObservedObject private var camera = PhotoRouter.shared

    private var router: TabRouter { TabRouter.shared }

    var body: some View {
        card
            // Another photo, another tab, Stories, or the camera over it.
            .onChange(of: SongPlace(photo: topPhoto?.id, isUp: router.shown == .home && camera.cameraRequest == nil)) { _, _ in clip.end() }
            .background {
                // Scrolled away, up to the song's own row.
                if clip.isOn {
                    GeometryReader { geo in
                        Color.clear.onChange(of: geo.frame(in: .global).maxY < 60, initial: true) { _, isGone in
                            if isGone { clip.end() }
                        }
                    }
                }
            }
            .task(id: clip.isOn) { if clip.isOn { await clip.keepUp() } }
            .stopsSong(clip)
            .onDisappear { clip.end() }
    }

    private struct SongPlace: Equatable {
        var photo: String?
        var isUp: Bool
    }

    private var topPhoto: StoryPhoto? {
        switch top {
        case .unseen(let photos): return photos.isEmpty ? nil : photos[min(index, photos.count - 1)]
        case .caughtUp(let photo, _): return photo
        case .loading, .noCrew, .recap, .passed, .quiet: return nil
        }
    }

    private func playOrStop(_ photo: StoryPhoto) {
        guard let song = photo.item.song else { return }
        if clip.owner != photo.id { clip.show(Clip(song), .byHand, on: photo.id) }
        clip.tap()
    }

    private func songRow(_ photo: StoryPhoto) -> SongRow? {
        photo.item.song.map { song in
            SongRow(song: song, button: clip.button(for: Clip(song), .byHand, on: photo.id), tapSound: { playOrStop(photo) })
        }
    }

    /// The photo is one element for VoiceOver, so what its song's buttons do is among its actions.
    @ViewBuilder
    private func songActions(_ photo: StoryPhoto) -> some View {
        if let row = songRow(photo) {
            if let button = row.button { Button(button.label) { playOrStop(photo) } }
            Button("Open in Apple Music") { SongRow.open(row.song) }
        }
    }

    @ViewBuilder
    private var card: some View {
        switch top {
        case .loading:
            HomeTopCard(kicker: "", title: "Getting your Crews…", sub: "") { plain }
        case .noCrew:
            HomeTopCard(kicker: "", title: "You’re not in a Crew yet",
                        sub: "Your friends’ photos and the board live there.") { plain }
                .overlay {
                    Button("Join or start a Crew", action: join)
                        .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                }
        case .quiet:
            HomeTopCard(kicker: picked?.name ?? "This week", title: "No photos yet this week",
                        sub: "The first one from class shows up here.") { plain }
                .accessibilityElement(children: .combine)
        case .recap(let card):
            recapCard(card)
        case .passed(let overtake, let crew):
            passedCard(overtake, crew: crew)
        case .unseen(let photos):
            unseenCard(photos)
        case .caughtUp(let photo, let isToday):
            caughtUpCard(photo, isToday: isToday)
        }
    }

    private var plain: some View { Color(uiColor: UIColor(hex: 0x2A2019)) }

    private func watch(_ photo: StoryPhoto) {
        router.openStories(crewID: router.homeCrewID, start: .photo(photo.id))
    }

    // MARK: Unseen photos

    private struct PhotoWords {
        var kicker: String
        var trailing: String?
        var title: String
        var sub: String
    }

    private func unseenCard(_ photos: [StoryPhoto]) -> some View {
        let i = min(index, photos.count - 1)
        let photo = photos[i]
        let text = unseenText(photo, position: i, count: photos.count)
        let position = photos.count > 1 ? "photo \(i + 1) of \(photos.count) you haven’t seen" : "new photo"
        return PhotoTop(photo: photo, kicker: text.kicker, trailing: text.trailing, title: text.title, sub: text.sub, song: songRow(photo))
            .id(photo.id)
            .transition(.opacity)
            .onTapGesture { watch(photo) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(photo, extra: position))
            .accessibilityHint("Opens Stories")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { watch(photo) }
            .accessibilityActions { songActions(photo) }
            .accessibilityAdjustableAction { direction in
                step(direction == .increment ? 1 : -1, count: photos.count)
            }
            .onChange(of: router.homeCrewID) { _, _ in index = 0 }
            // Past the last photo (or before the first) a swipe goes on to the next tab.
            .background {
                SwipeZone(moves: { photos.indices.contains(i + $0.rawValue) }, goes: { step($0.rawValue, count: photos.count) })
            }
    }

    private func step(_ by: Int, count: Int) {
        withAnimation(.easeInOut(duration: 0.2)) { index = min(max(0, min(index, count - 1) + by), count - 1) }
    }

    /// As drawn: short with "All" and a Crew or two, with the counts for one Crew or many.
    private func unseenText(_ photo: StoryPhoto, position: Int, count: Int) -> PhotoWords {
        let whoAndWhere = CrewScreens.place(photo)
        let verified = CrewScreens.isVerified(photo)
        let title = photo.caption.map(CrewCopy.quoted) ?? whoAndWhere
        let place = photo.caption == nil ? "● New" : whoAndWhere
        if picked == nil && crews.count <= 2 {
            return PhotoWords(kicker: place, trailing: count > 1 ? "\(position + 1) of \(count)" : nil, title: title,
                             sub: CrewCopy.ago(photo.createdAt, now: now, style: .long) + (verified ? ", verified ✓" : ""))
        }
        let more = count - position - 1
        let next = more > 0 ? "\(more) more unseen · swipe for next" : "tap to watch"
        return PhotoWords(kicker: picked == nil ? place : "● New · \(CrewCopy.ago(photo.createdAt, now: now, style: .medium))",
                         trailing: count > 1 ? "Photo \(position + 1) of \(count) unseen" : "1 unseen photo", title: title,
                         sub: verified ? "✓ Verified · \(next)" : next.prefix(1).uppercased() + next.dropFirst())
    }

    private func spoken(_ photo: StoryPhoto, extra: String) -> String {
        var parts = [CrewScreens.place(photo)]
        if let caption = photo.caption { parts.append(caption) }
        parts.append(CrewCopy.ago(photo.createdAt, now: now, style: .long))
        if CrewScreens.isVerified(photo) { parts.append("verified") }
        if let badge = photo.item.badge { parts.append("with the \(BadgeWords.title(badge)) badge") }
        if let song = photo.item.song { parts.append("with the song \(song.spoken)") }
        parts.append(extra)
        return parts.joined(separator: ", ")
    }

    // MARK: All caught up

    private func caughtUpCard(_ photo: StoryPhoto, isToday: Bool) -> some View {
        let place = CrewScreens.place(photo)
        let reactions = (CrewScreens.entry(photo)?.reactions ?? []).sorted { $0.count > $1.count }
        let kicker = reactions.isEmpty ? "✓ All caught up" : "✓ All caught up · most reacted \(isToday ? "today" : "this week")"
        var parts = reactions.prefix(3).map { "\($0.emoji) \($0.count)" }
        if parts.isEmpty {
            parts = [photo.caption == nil ? CrewCopy.ago(photo.createdAt, now: now, style: .long) : place]
        }
        parts.append("from \(CrewScreens.crewName(photo.crewID))")
        let sub = parts.joined(separator: " · ")
        return PhotoTop(photo: photo, kicker: kicker, trailing: nil, title: photo.caption.map(CrewCopy.quoted) ?? place, sub: sub,
                        song: songRow(photo))
            .onTapGesture { watch(photo) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("All caught up. " + spoken(photo, extra: sub))
            .accessibilityHint("Opens Stories")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { watch(photo) }
            .accessibilityActions { songActions(photo) }
    }

    // MARK: Someone passes you

    private func openBoard(_ o: Overtake, crew: CrewLook) {
        if o.id != HomeTop.previewID { SeenPhotosStore.shared.mark(o.id) }
        router.openBoard(crewID: crew.id)
    }

    private func passedCard(_ o: Overtake, crew: CrewLook) -> some View {
        let name = crew.memberName(o.memberID)
        let chance = CrewCopy.passedNote(CrewScreens.nextClassNote(o.mine, o.theirs, now: now), left: CrewScreens.upcoming(now: now).count)
        // About these two: the one next to me on the board can be someone else by now.
        let mine = crew.percent(o.mine), theirs = crew.percent(o.theirs)
        return HomeTopCard(kicker: "⚡ Just happened", trailing: picked == nil && crews.count > 1 ? crew.name : nil,
                           title: "\(name) just went ahead of you", sub: chance.isEmpty ? "Tap for the board" : "\(chance) · tap for the board",
                           duel: HomeDuel(mine: mine, theirs: theirs, name: name)) {
            DuelPortraits(mine: o.mine.memberID, theirs: o.theirs.memberID)
        }
        .onTapGesture { openBoard(o, crew: crew) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Just happened in \(crew.name): \(name) just went ahead of you, \(theirs) to your \(mine). \(chance)")
        .accessibilityHint("Opens the board")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openBoard(o, crew: crew) }
    }

    // MARK: Sunday recap

    private func recapCard(_ card: RecapTurn.Card) -> some View {
        let recap = card.recap
        let crew = crews.first { $0.id == card.crewID }
        let names = Dictionary((crew?.snapshot?.members ?? []).map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        let me = CrewScreens.myID
        let title = CrewCopy.recapTitle(recap, names: names, me: me)
        let sub = CrewCopy.recapSub(recap, me: me)
        // Under "All" it's one Crew's: which one. With its name picked above, that says it.
        let named = crews.count > 1 && picked == nil ? crew?.name : nil
        return HomeTopCard(kicker: "▶\u{FE0E} Last week · your recap is ready", trailing: named, title: title, sub: sub) {
            LastWeekMosaic(crewID: card.crewID, week: recap.interval)
        }
        .onTapGesture { openRecap(card) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last week’s recap\(named.map { " in \($0)" } ?? "") is ready. \(title). \(sub)")
        .accessibilityHint("Plays the recap")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openRecap(card) }
    }
}

/// A photo at the top of Home, with its selfie and its badge.
private struct PhotoTop: View {
    var photo: StoryPhoto
    var kicker: String
    var trailing: String?
    var title: String
    var sub: String
    var song: SongRow?

    @State private var hasSelfie = false
    @Environment(\.dynamicTypeSize) private var textSize

    @Environment(\.crewNamesBottom) private var namesBottom

    private static let selfie = SelfieSpot(height: 93, top: 108)

    var body: some View {
        let showsSelfie = !textSize.isAccessibilitySize   // the words need the room; Stories shows it
        HomeTopCard(kicker: kicker, trailing: trailing, title: title, sub: sub, song: song) {
            // On the photo, so under the film and the words.
            SharedPhotoView(photoID: photo.photoID, label: CrewScreens.label(photo), crewID: photo.crewID, crop: .home,
                            badge: SharedPhotoView.Sticker(photo.item, size: 72, selfie: hasSelfie && showsSelfie ? Self.selfie : nil,
                                                           top: max(56, namesBottom)),
                            sharpUpTo: SharedPhotoView.fullScreen)
        }
        .overlay(alignment: .topTrailing) {
            if showsSelfie {
                PhotoSelfie(photoID: photo.photoID, crewID: photo.crewID, height: Self.selfie.height, onLoad: { hasSelfie = $0 })
                    .padding(.top, Self.selfie.top)
                    .padding(.trailing, Self.selfie.trailing)
            }
        }
    }
}

/// Up to nine photos of last week, three by three as drawn (fewer: two by two, or one).
private struct LastWeekMosaic: View {
    var crewID: String
    var week: DateInterval

    private var lastWeek: [StoryPhoto] {
        (SocialModel.shared.crewSnapshots[crewID]?.posts ?? [])
            .filter { week.start <= $0.createdAt && $0.createdAt < week.end }
            .compactMap { StoryPhoto(crewID: crewID, item: $0) }
    }

    var body: some View {
        let photos = lastWeek
        let side = photos.count >= 9 ? 3 : (photos.count >= 4 ? 2 : min(1, photos.count))
        if side == 0 {
            Color(uiColor: UIColor(hex: 0x2A2019))
        } else {
            VStack(spacing: 3) {
                ForEach(0..<side, id: \.self) { row in
                    HStack(spacing: 3) {
                        ForEach(0..<side, id: \.self) { column in
                            tile(photos[row * side + column], crop: side == 1 ? .home : .tile)
                        }
                    }
                }
            }
        }
    }

    private func tile(_ photo: StoryPhoto, crop: StandInArt.Crop) -> some View {
        SharedPhotoView(photoID: photo.photoID, label: CrewScreens.label(photo), crewID: crewID, crop: crop,
                        sharpUpTo: crop == .home ? SharedPhotoView.fullScreen : nil)   // one photo fills the top
    }
}
