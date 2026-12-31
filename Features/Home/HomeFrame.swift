import SwiftUI
import ClassDomain
import ClassSync

/// What the one big thing on Home is (decision D60): the camera while a class is on, otherwise a photo. Without a
/// photo it says where the first one goes. `HomeMoment` decides the words above it.
enum HomeFrame {
    case loading
    /// The round button that opens the camera for the class that's on.
    case camera(occurrenceID: String, label: String)
    /// One thing to tap: join a Crew, or add my classes.
    case ask(button: String)
    case recap(RecapTurn.Card)
    /// Photos of mine of today, in order: the class that's on, or the day that's over.
    case mine([Mine])
    /// A photo of a friend. `new`: how many I haven't seen, this one included.
    case photo(StoryPhoto, new: Int)
    case empty(words: String)

    /// A photo I took today.
    struct Mine: Identifiable {
        var id: String
        var label: String
        /// The same photo in the Crew on screen; nil when it wasn't sent there (yet).
        var shared: StoryPhoto?
        /// Which Crews have it; nil when nobody can say.
        var place: PhotoPlace? = nil
    }

    var isAsking: Bool { if case .ask = self { return true } else { return false } }

    /// Which photos a tap on it opens.
    var opens: HomePhotosButton.Frame {
        switch self {
        case .photo: return .friends
        case .mine(let photos): return photos.suffix(Self.mostStrips).contains { $0.shared != nil } ? .mine : .other
        case .loading, .camera, .ask, .recap, .empty: return .other
        }
    }

    /// More photos of mine than this don't fit: the last ones, so that each one can still be seen.
    static let mostStrips = 3

    /// - Parameters:
    ///   - crew: the one on screen; nil: I'm in none.
    ///   - classOn: the class to photograph now.
    ///   - mine: my photos of today's classes.
    ///   - taken: my photo of the class that's on.
    ///   - seen: the photos I've seen; nil to show every photo as seen.
    @MainActor
    static func decide(_ moment: HomeMoment, crew: CrewLook?, classOn: ClassOccurrence?, mine: [Mine], taken: Mine?,
                       recap: RecapTurn.Card?, seen: Set<String>?, me: String?, now: Date, calendar: Calendar) -> HomeFrame {
        switch moment {
        case .classIsOn(let label):
            if let classOn { return .camera(occurrenceID: classOn.id, label: label) }
        case .photoIsIn:
            if let taken { return .mine([taken]) }
        case .weekIsOver:
            if let recap { return .recap(recap) }
        case .noCrew:
            return .ask(button: "Join or start a Crew")
        case .needsClasses, .unreadable, .dayIsDone, .next, .nothingComing:
            break
        }
        guard let crew else { return .loading }
        guard crew.snapshot != nil else { return .loading }
        let unseen = seen.map { Stories.unseen(crew.photos, seen: $0, me: me) } ?? []
        if let first = unseen.first { return .photo(first, new: unseen.count) }
        if case .dayIsDone = moment, !mine.isEmpty { return .mine(mine) }
        let counts = Dictionary(crew.photos.map { ($0.id, CrewScreens.mostReactedCopy($0).count) }, uniquingKeysWith: { a, _ in a })
        if let best = Stories.mostReacted(crew.photos, reactions: counts, at: now, calendar: calendar) {
            return .photo(CrewScreens.mostReactedCopy(best.photo).photo, new: 0)
        }
        if case .needsClasses = moment { return .ask(button: "Add my classes") }
        if case .next(_, isFirst: true) = moment { return .empty(words: "Your first photo goes here") }
        return .empty(words: "This week’s first photo goes here")
    }
}

/// The frame itself.
struct HomeFrameView: View {
    var frame: HomeFrame
    var crewName: String
    var height: CGFloat
    var now: Date
    var ask: () -> Void
    var openRecap: (RecapTurn.Card) -> Void
    var openPhoto: (StoryPhoto) -> Void
    /// The way to the Crew's photos when a tap on the frame isn't one.
    var photosButton: HomePhotosButton?
    var openPhotos: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var textSize

    private static let radius: CGFloat = 34

    var body: some View {
        // Beside the frame's own button, not in it. Very large words would cover what's in the frame: below it then.
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                framed
                if let photosButton { corner(photosButton) }
            }
        } else {
            framed.overlay(alignment: .topTrailing) {
                // 44 pt to tap, and 16 pt from the edge as drawn.
                if let photosButton { corner(photosButton).padding(.top, 10).padding(.trailing, 16) }
            }
        }
    }

    private var framed: some View {
        inside
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Theme.raised)
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    }

    // MARK: The way to the photos

    private func corner(_ button: HomePhotosButton) -> some View {
        Button(action: openPhotos) {
            Group {
                switch button {
                case .new(let count): pillWords(Self.new(count), text: Theme.onAccent, fill: Theme.accent)
                case .photos: pillWords("Photos", text: Theme.ink, fill: Theme.background)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Self.spoken(button))
        .accessibilityHint("Opens the photos")
        .accessibilityIdentifier("home.photos")
    }

    private func pillWords(_ words: String, text: Color, fill: Color) -> some View {
        Text(words)
            .font(.figtree(size: 15, .semibold, relativeTo: .subheadline))
            .foregroundStyle(text)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(fill, in: Capsule())
    }

    private static func new(_ count: Int) -> String { "\(count) new" }
    private static func spoken(_ button: HomePhotosButton) -> String {
        if case .new(let count) = button { return spokenNew(count) }
        return "Photos"
    }
    private static func spokenNew(_ count: Int) -> String { "\(count) new \(count == 1 ? "photo" : "photos")" }

    @ViewBuilder
    private var inside: some View {
        switch frame {
        case .loading:
            ProgressView().accessibilityLabel("Loading photos")
        case .camera(let id, let label): camera(id, label: label)
        case .ask(let button): asking(button)
        case .recap(let card): recap(card)
        case .mine(let photos): mine(photos)
        case .photo(let photo, let new): friend(photo, new: new)
        case .empty(let words): empty(words)
        }
    }

    // MARK: The camera

    private func camera(_ occurrenceID: String, label: String) -> some View {
        Button { PhotoRouter.shared.show(occurrenceID: occurrenceID) } label: {
            VStack(spacing: 22) {
                ZStack {
                    Circle().strokeBorder(Theme.accent, lineWidth: 4).frame(width: 136, height: 136)
                    Circle().fill(Theme.background).frame(width: 128, height: 128)
                    Circle().fill(Theme.accent).frame(width: 112, height: 112)
                    SVGIcon.camera.stroked(size: 44, lineWidth: 1.9).foregroundStyle(Theme.onAccent)
                }
                pill("Take your photo", size: 29)
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: height)
            .background { classroom(label, opacity: 0.55) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Take your photo of \(label)")
        .accessibilityHint("Opens the camera")
        .accessibilityIdentifier("home.camera")
    }

    /// Words over the drawn classroom, on the page's own colour so that they can be read in light and dark.
    private func pill(_ words: String, size: CGFloat) -> some View {
        Text(words)
            .titleFont(size: size, relativeTo: .title)
            .foregroundStyle(Theme.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func classroom(_ label: String, opacity: Double) -> some View {
        Color.clear
            .overlay {
                Image(uiImage: StandInArt.classroom(label, crop: .home)).resizable().scaledToFill().opacity(opacity)
            }
            .clipped()
            .accessibilityHidden(true)
    }

    // MARK: Without a photo

    private func asking(_ button: String) -> some View {
        VStack {
            Button(button, action: ask)
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                .accessibilityIdentifier("home.step")
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: height)
        .background { classroom("", opacity: 0.4) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.empty")
    }

    private func empty(_ words: String) -> some View {
        pill(words, size: 23)
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: height)
            .background { classroom("", opacity: 0.4) }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.empty")
    }

    // MARK: Last week

    private func recap(_ card: RecapTurn.Card) -> some View {
        Button { openRecap(card) } label: {
            Text("Watch the recap")
                .font(.figtree(size: 18, .bold, relativeTo: .headline))
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 26)
                .padding(.vertical, 12)
                .frame(minHeight: 56)
                .background(Theme.accent, in: Capsule())
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: height)
                .background { LastWeekMosaic(crewID: card.crewID, week: card.recap.interval) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Watch the recap of last week")
        .accessibilityIdentifier("home.recap")
    }

    // MARK: My photos

    /// One, or up to three of the day as strips.
    private func mine(_ photos: [HomeFrame.Mine]) -> some View {
        let shown = Array(photos.suffix(HomeFrame.mostStrips))
        return VStack(spacing: 4) {
            ForEach(shown) { photo in
                strip(photo, height: (height - 4 * CGFloat(shown.count - 1)) / CGFloat(shown.count), isAlone: shown.count == 1)
            }
        }
    }

    @ViewBuilder
    private func strip(_ photo: HomeFrame.Mine, height: CGFloat, isAlone: Bool) -> some View {
        let place: PhotoPlace = photo.shared != nil ? .here : photo.place ?? .onlyMine
        let sent = place.words(shown: crewName) { id in
            SocialModel.shared.crewChoices.first { $0.groupID == id }?.groupName ?? "another Crew"
        }
        let spoken = ["Your photo of \(photo.label)", isAlone ? sent : nil, isAlone ? photo.shared?.caption.map(CrewCopy.quoted) : nil]
            .compactMap { $0 }.joined(separator: ". ")
        let look = words(face: { MyAvatar(size: 36) }, name: isAlone ? "You" : photo.label, line: isAlone ? sent : nil,
                         caption: isAlone ? photo.shared?.caption : nil, height: height)
            .background {
                if isAlone, let shared = photo.shared {
                    picture(shared)
                } else {
                    MyPhotoView(photoID: photo.id, label: photo.label, crop: isAlone ? .home : .tile)
                }
            }
            .clipped()
        if let shared = photo.shared {
            Button { openPhoto(shared) } label: { look.contentShape(Rectangle()) }
                .buttonStyle(.pressable)
                .accessibilityLabel(spoken)
                .accessibilityHint("Opens the photo")
                .accessibilityIdentifier("home.mine")
        } else {
            look
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityIdentifier("home.mine")
        }
    }

    // MARK: A friend's photo

    private func friend(_ photo: StoryPhoto, new: Int) -> some View {
        let name = CrewScreens.name(photo.memberID)
        let line = "\(CrewScreens.label(photo)), \(CrewCopy.ago(photo.createdAt, now: now, style: .medium))"
        return Button { openPhoto(photo) } label: {
            words(face: { MemberAvatar(memberID: photo.memberID, name: name, size: 36) }, name: name, line: line,
                  caption: photo.caption, height: height)
                .background { picture(photo) }
                .overlay(alignment: .topTrailing) {
                    if new > 0 { pillWords(Self.new(new), text: Theme.onAccent, fill: Theme.accent).padding(16) }
                }
                .clipped()
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel([new > 0 ? Self.spokenNew(new) : nil, "\(name), \(line)",
                             photo.caption.map(CrewCopy.quoted)].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens the photo")
        .accessibilityIdentifier("home.photo")
    }

    private func picture(_ photo: StoryPhoto) -> some View {
        SharedPhotoView(photoID: photo.photoID, label: CrewScreens.label(photo), crewID: photo.crewID, crop: .home,
                        sharpUpTo: SharedPhotoView.fullScreen)
    }

    /// Who and when, and what they said, at the bottom of a photo.
    private func words<Face: View>(@ViewBuilder face: () -> Face, name: String, line: String?, caption: String?,
                                   height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                face()
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.figtree(size: 17, .semibold, relativeTo: .headline))
                    if let line { Text(line).font(.figtree(size: 15, relativeTo: .subheadline)).foregroundStyle(PhotoText.soft) }
                }
            }
            if let caption, !caption.isEmpty {
                BalancedText {
                    Text(caption).titleFont(size: 29, relativeTo: .title).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .photoScrim(.bottom, fade: textSize.isAccessibilitySize ? 60 : 110)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
        .environment(\.colorScheme, .dark)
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
            Theme.raised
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
                        sharpUpTo: crop == .home ? SharedPhotoView.fullScreen : nil)   // one photo fills the frame
    }
}
