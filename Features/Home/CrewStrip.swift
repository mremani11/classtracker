import SwiftUI

/// The Crew names over the photo on Home and the Board: plain text, a short line under the picked one that
/// glides to the next, an apricot dot for unseen photos. With many Crews they slide sideways and the arrow opens the list.
struct CrewStrip: View {
    struct Item: Identifiable, Hashable {
        /// Nil: "All".
        var crewID: String?
        var name: String
        var hasNew = false

        var id: String { crewID ?? "\u{0}all" }
    }

    var items: [Item]
    var selected: String?
    /// On the Board, while it goes from one Crew to another: where the line is.
    var move: (from: String, to: String, part: CGFloat)?
    var pick: (String?) -> Void
    var openList: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// More names than this always slide.
    static let mostCentred = 4

    private static func id(_ crewID: String?) -> String { Item(crewID: crewID, name: "").id }

    private var picked: Picked {
        guard let move else { return Picked(id: Self.id(selected)) }
        return Picked(id: move.from, next: move.to, part: move.part)
    }

    var body: some View {
        Group {
            if items.count > Self.mostCentred {
                sliding
            } else {
                ViewThatFits(in: .horizontal) {
                    names(items)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                    sliding
                }
            }
        }
        .animation(Picked.glide(reduceMotion: reduceMotion), value: selected)
    }

    /// The picked one stays in sight, next to "All".
    private var slidingOrder: [Item] {
        guard let i = items.firstIndex(where: { $0.crewID == selected }), i > 2 else { return items }
        var rest = items
        let picked = rest.remove(at: i)
        rest.insert(picked, at: items[0].crewID == nil ? 1 : 0)
        return rest
    }

    private var sliding: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                names(slidingOrder)
                    .padding(.trailing, 24)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            Button(action: openList) {
                SVGIcon.chevronDown.stroked(size: 20, lineWidth: 2.6)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("See all Crews")
            .accessibilityIdentifier("crews.switcher")
        }
        .padding(.horizontal, 8)
        .foregroundStyle(.white)
        .background { SwipeZone() }
    }

    private func names(_ list: [Item]) -> some View {
        HStack(spacing: 2) { ForEach(list, content: name) }
            .pickedLine(picked, color: .white, bottom: 5)
    }

    private func name(_ item: Item) -> some View {
        let on = item.crewID == selected
        let share = picked.share(item.id)
        return Button {
            Haptics.tap()
            pick(item.crewID)
        } label: {
            // Bold is wider: its room is always kept, so the names stay put when another one is picked.
            Text(item.name)
                .font(.figtree(size: 17, .bold, relativeTo: .headline))
                .foregroundStyle(.white)
                .opacity(share)
                .overlay {
                    Text(item.name)
                        .font(.figtree(size: 17, .medium, relativeTo: .headline))
                        .foregroundStyle(PhotoText.soft)
                        .fixedSize()
                        .opacity(1 - share)
                }
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minWidth: 44, minHeight: 44)
                .overlay(alignment: .topTrailing) {
                    if item.hasNew && !on {
                        Circle().fill(Theme.accent).frame(width: 7, height: 7).padding(.top, 11).padding(.trailing, 3)
                    }
                }
                .contentShape(Rectangle())
                .pickSpot(item.id)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(item.hasNew && !on ? "\(item.name), new photos" : item.name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("crews.pick.\(item.name)")
    }
}

/// "Your crews": the full list, from the arrow.
struct CrewListSheet: View {
    var crews: [CrewLook]
    var showsAll: Bool
    var selected: String?
    var pick: (String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your crews")
                .titleFont(size: 22, relativeTo: .title2)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 22)
                .padding(.top, 24)
                .padding(.bottom, 10)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 0) {
                    if showsAll {
                        let new = crews.reduce(0) { $0 + $1.unseen }
                        row(id: nil, title: "All crews", note: "Newest first" + (new > 0 ? " · \(new) new" : ""), rank: nil,
                            people: Array(crews.flatMap(\.memberIDs).uniqued().prefix(5)))
                    }
                    ForEach(crews) { crew in
                        row(id: crew.id, title: crew.name,
                            note: (crew.snapshot == nil ? "Loading…" : crew.gapText)
                                + (crew.unseen > 0 ? " · \(crew.unseen) new" : ""),
                            rank: crew.standing?.place, people: crew.memberIDs)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 34)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.fraction(0.79), .large])
        .presentationCornerRadius(34)
        .presentationBackground(Theme.bar)
        .presentationDragIndicator(.visible)
    }

    private func row(id: String?, title: String, note: String, rank: Int?, people: [String]) -> some View {
        let on = id == selected
        return Button {
            pick(id)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                CrewDisc(memberIDs: people.filter { $0 != CrewScreens.myID })
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.figtree(size: 16, .semibold, relativeTo: .callout)).foregroundStyle(Theme.ink)
                    Text(note).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                }
                Spacer(minLength: 8)
                if let rank {
                    Text("#\(rank)").titleFont(size: 18, relativeTo: .headline).foregroundStyle(Theme.ink)
                }
                Text(on ? "✓" : " ")
                    .font(.figtree(size: 16, .semibold, relativeTo: .callout))
                    .foregroundStyle(Theme.accentLine)
                    .frame(minWidth: 14)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(on ? Theme.raised : Color.clear, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Four faces of a Crew in one circle.
struct CrewDisc: View {
    var memberIDs: [String]
    var size: CGFloat = 38

    var body: some View {
        let ids = Array(memberIDs.prefix(4))
        VStack(spacing: 1) {
            HStack(spacing: 1) { quarter(ids, 0); quarter(ids, 1) }
            HStack(spacing: 1) { quarter(ids, 2); quarter(ids, 3) }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func quarter(_ ids: [String], _ i: Int) -> some View {
        if ids.isEmpty {
            Theme.raised
        } else {
            // Too small for a silhouette: the person's colour, or their picture.
            let id = ids[i % ids.count]
            if SocialModel.shared.profilePicture(id) != nil {
                MemberPortrait(memberID: id)
            } else {
                Color(uiColor: UIColor(hex: StandInArt.personTone(id)))
            }
        }
    }
}

extension Array where Element: Hashable {
    /// The same elements, each once, in order.
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
