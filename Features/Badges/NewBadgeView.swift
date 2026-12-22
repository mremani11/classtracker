import SwiftUI
import UIKit
import ClassDomain
import ClassSync

extension View {
    /// Shows a new badge full screen when there is one (`BadgeCenter`). Put it once on the tab shell.
    func newBadgeMoments() -> some View { modifier(NewBadgeMoments()) }
}

private struct NewBadgeMoments: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    /// Look once per opening of the app, not in the middle of something.
    @State private var shouldLook = true

    private var center: BadgeCenter { BadgeCenter.shared }

    func body(content: Content) -> some View {
        content
            .task { await look() }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                shouldLook = true
                Task { await look() }
            }
            .onChange(of: AppDataModel.shared.lastLoaded) { _, _ in Task { await look() } }
            .onChange(of: RecapCenter.shared.takeover == nil) { _, closed in
                guard closed else { return }
                shouldLook = true
                Task { await look() }
            }
            .fullScreenCover(isPresented: Binding(
                get: { !center.showing.isEmpty },
                set: { shown in
                    if !shown {
                        center.finish()
                        RecapCenter.shared.check()
                    }
                }
            )) {
                NewBadgeFlow(badges: center.showing)
            }
    }

    private func look() async {
        guard shouldLook else { return }
        // The weekly recap goes first: give it a moment to open.
        try? await Task.sleep(for: .seconds(1.5))
        // Or longer, while it's waiting for the newest data.
        while RecapCenter.shared.isComing, shouldLook, scenePhase == .active { try? await Task.sleep(for: .seconds(0.5)) }
        guard shouldLook, scenePhase == .active, AppDataModel.shared.stats != nil,
              RecapCenter.shared.takeover == nil else { return }
        shouldLook = false
        center.check()
    }
}

/// One badge after another, then the shelf if one was put on my picture.
struct NewBadgeFlow: View {
    /// Kept for the whole flow, also while the cover closes.
    @State private var badges: [ClassDomain.Badge]

    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var placing: FeedItem?
    @State private var showsShelf = false
    /// The shelf comes at the end when a badge went on my picture, or didn't fit.
    @State private var endsOnShelf = false
    @State private var error: String?

    private var social: SocialModel { SocialModel.shared }

    init(badges: [ClassDomain.Badge]) {
        _badges = State(initialValue: badges)
    }

    var body: some View {
        ZStack {
            if showsShelf {
                BadgeShelfView()
            } else if badges.indices.contains(index) {
                let badge = badges[index]
                if let placing {
                    PlaceBadgeView(kind: badge.kind, item: placing, crewID: social.snapshot?.group.id,
                                   onClose: { self.placing = nil }, onDone: next)
                } else {
                    NewBadgeView(badge: badge, others: others(badge.kind),
                                 crewSize: social.snapshot?.members.count ?? 1, hasPhoto: photo(badge) != nil, error: error,
                                 onWear: { wear(badge.kind) }, onPhoto: { placing = photo(badge) }, onClose: next)
                        .id(badge.id)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: showsShelf)
        .animation(.easeInOut(duration: 0.25), value: placing)
        .tendanceTheme()
    }

    private func next() {
        placing = nil
        error = nil
        if index + 1 < badges.count {
            index += 1
        } else if endsOnShelf {
            showsShelf = true
        } else {
            dismiss()
        }
    }

    private func wear(_ kind: BadgeKind) {
        let worn = social.me.map { social.wornBadges($0.id) } ?? []
        // With 3 on already the shelf says to take one off.
        if !worn.contains(kind), worn.count < WornBadges.maxWorn {
            if let message = social.setWornBadges(worn + [kind]) {
                withAnimation { error = message }
                Haptics.warning()
                return
            }
            Haptics.success()
        }
        endsOnShelf = true
        next()
    }

    private func photo(_ badge: ClassDomain.Badge) -> FeedItem? {
        guard let snapshot = social.snapshot, let me = social.me else { return nil }
        return BadgeShelf.photo(for: badge, by: me.id, posts: snapshot.posts, sessions: snapshot.summaries,
                                calendar: social.calendar)
    }

    private func others(_ kind: BadgeKind) -> [String] {
        guard let snapshot = social.snapshot else { return [] }
        return BadgeShelf.holders(of: kind, memberIDs: snapshot.group.memberIDs, sessions: snapshot.summaries,
                                  calendar: social.calendar, at: .now)
            .filter { $0 != social.me?.id }
            .map { social.name($0) }
    }
}

/// The new-badge moment (`docs/design/screens/10-badge-new.jpg`), in the badge's colour.
struct NewBadgeView: View {
    let badge: ClassDomain.Badge
    /// Names of the other Crew members who have it.
    var others: [String]
    var crewSize: Int
    /// There's a photo of mine to put it on.
    var hasPhoto: Bool
    /// Why it couldn't be put on my profile.
    var error: String? = nil
    var onWear: () -> Void
    var onPhoto: () -> Void
    var onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        let ink = BadgeTone.of(badge.kind)?.icon ?? Theme.ink
        let line = [BadgeWords.moment(badge), BadgeWords.rarity(others: others, crewSize: crewSize)]
            .compactMap { $0 }.joined(separator: "\n")
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 60)
                    BadgeSquare(kind: badge.kind, size: 230, fill: Printed.hex(0xF7F1E6), icon: ink, border: .white, borderWidth: 10)
                        .background {
                            RoundedRectangle(cornerRadius: 230 * BadgeSquare.cornerRatio).fill(.white)
                                .shadow(color: Printed.hex(0x14202A).opacity(0.28), radius: 15, x: 0, y: 18)
                        }
                        .rotationEffect(.degrees(shown || reduceMotion ? -9 : -40))
                        .scaleEffect(shown || reduceMotion ? 1 : 0.3)
                        .opacity(shown ? 1 : 0)
                    Text(BadgeWords.title(badge.kind))
                        .titleFont(size: 52, relativeTo: .largeTitle)
                        .minimumScaleFactor(0.6)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 70)
                    Text(line)
                        .font(.figtree(size: 18, relativeTo: .body))
                        .lineSpacing(4)
                        .padding(.top, 10)
                    Spacer(minLength: 20)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(ink)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if let error {
                    // In the badge's own dark colour: the usual error colour can't be read on every badge.
                    Label(error, systemImage: "exclamationmark.circle.fill")
                        .font(.figtree(.subheadline, .semibold))
                        .foregroundStyle(ink)
                }
                Button("Stick it on my profile", action: onWear)
                    .buttonStyle(WidePillStyle(fill: ink, text: .white))
                if hasPhoto {
                    Button("Put it on the photo", action: onPhoto)
                        .buttonStyle(WidePillStyle(fill: .clear, text: ink, outline: ink))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
        .overlay(alignment: .topTrailing) {
            PlainIconButton(icon: .close, label: "Not now", color: ink, action: onClose)
                .padding(.trailing, 10)
        }
        .background {
            ZStack {
                BadgeSquare.fill(badge.kind)
                ConfettiLayer()
            }
            .ignoresSafeArea()
        }
        .preferredColorScheme(.light)
        .onAppear {
            withAnimation(reduceMotion ? .easeIn(duration: 0.6) : .spring(response: 0.55, dampingFraction: 0.6)) { shown = true }
            Haptics.success()
        }
    }
}

/// "Drag the badge where you want it" (`docs/design/screens/10-badge-on-photo.jpg`).
struct PlaceBadgeView: View {
    var kind: BadgeKind
    var item: FeedItem
    var crewID: String?
    var onClose: () -> Void
    var onDone: () -> Void

    /// As drawn, and the room it keeps from the edges.
    private static let size: CGFloat = 128
    private static let room: Double = 144

    @State private var photo: UIImage?
    /// Nil: not moved yet.
    @State private var position: BadgePosition?
    @State private var dragStart: CGPoint?
    @State private var viewSize: CGSize = .zero
    /// The photo's lower edge and the top of the words and the button on it, on the screen.
    @State private var viewBottom: CGFloat = 0
    @State private var footerTop: CGFloat?
    @State private var saving = false
    @State private var error: String?

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        GeometryReader { geo in
            let fill = PhotoPlacement(photo: photo?.size, in: geo.size)
            ZStack {
                RecapPhoto(image: photo, key: item.id)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                PhotoShade()
                badge(fill)
            }
            .onChange(of: geo.frame(in: .global), initial: true) { _, frame in
                viewSize = frame.size
                viewBottom = frame.maxY
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) { footer }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task(id: item.id) {
            if case .photo(let photoID, _, _) = item.kind { photo = await social.image(photoID, in: crewID) }
        }
    }

    /// Where it is now: where I dragged it, where it was, or as drawn (right of the middle).
    private func place(_ fill: PhotoPlacement, in size: CGSize) -> CGPoint {
        let known = position ?? (item.badge == kind ? item.badgePosition : nil)
        let point = known.map { fill.point($0) } ?? CGPoint(x: size.width * 0.776, y: size.height * 0.533)
        return keep(point, fill)
    }

    /// On the photo, and never under the words or the button.
    private func keep(_ point: CGPoint, _ fill: PhotoPlacement) -> CGPoint {
        fill.keepingInside(point, size: Self.room, bottom: footerTop.map { Double(viewBottom - $0) } ?? 0)
    }

    private func badge(_ fill: PhotoPlacement) -> some View {
        let here = place(fill, in: viewSize == .zero ? CGSize(width: fill.frame.width, height: fill.frame.height) : viewSize)
        return BadgeSquare(kind: kind, size: Self.size, icon: BadgeTone.of(kind)?.icon, border: .white, borderWidth: 6)
            .rotationEffect(.degrees(10))
            .contentShape(Rectangle())
            .position(here)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let start = dragStart ?? here
                    dragStart = start
                    move(to: CGPoint(x: start.x + drag.translation.width, y: start.y + drag.translation.height), fill)
                }
                .onEnded { _ in dragStart = nil })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(BadgeWords.title(kind)) badge on the photo")
            .accessibilityHint("Drag it, or use the actions to move it")
            .accessibilityAction(named: "Move up") { move(to: CGPoint(x: here.x, y: here.y - 60), fill) }
            .accessibilityAction(named: "Move down") { move(to: CGPoint(x: here.x, y: here.y + 60), fill) }
            .accessibilityAction(named: "Move left") { move(to: CGPoint(x: here.x - 60, y: here.y), fill) }
            .accessibilityAction(named: "Move right") { move(to: CGPoint(x: here.x + 60, y: here.y), fill) }
    }

    private func move(to point: CGPoint, _ fill: PhotoPlacement) {
        position = fill.position(keep(point, fill))
    }

    private var header: some View {
        HStack(spacing: 10) {
            MemberAvatar(memberID: item.memberID, name: social.name(item.memberID), size: 40)
                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            VStack(alignment: .leading, spacing: 0) {
                Text(social.name(item.memberID)).font(.figtree(.callout, .bold))
                Text(when).font(.figtree(.footnote))
            }
            Spacer(minLength: 0)
            PlainIconButton(icon: .close, label: "Close", color: .white, action: onClose)
        }
        .foregroundStyle(.white)
        .padding(.leading, 20)
        .padding(.trailing, 10)
    }

    private var when: String {
        let time = item.createdAt.formatted(date: .omitted, time: .shortened)
        let day = Calendar.current.isDateInToday(item.createdAt) ? "Today" : item.createdAt.formatted(.dateTime.weekday(.wide))
        return "\(day), \(time)"
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if case .photo(_, _, let caption?) = item.kind, !caption.isEmpty {
                Text("“\(caption)”").titleFont(size: 30, relativeTo: .title)
            }
            Text("Drag the badge where you want it.")
                .font(.figtree(.callout))
                .padding(.top, 10)
            InlineError(message: error).padding(.top, 8)
            Button("Done", action: save)
                .buttonStyle(WidePillStyle.light)
                .disabled(saving)
                .padding(.top, 14)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { geo in
                Color.clear.onChange(of: geo.frame(in: .global).minY, initial: true) { _, top in footerTop = top }
            }
        }
    }

    private func save() {
        saving = true
        // Not moved: where it's shown.
        let fill = PhotoPlacement(photo: photo?.size, in: viewSize)
        let spot = position ?? fill.position(place(fill, in: viewSize))
        Task {
            let message = await social.setPostBadge(kind, at: spot, on: item.id, in: crewID)
            saving = false
            if let message {
                withAnimation { error = message }
                Haptics.warning()
            } else {
                Haptics.success()
                onDone()
            }
        }
    }
}
