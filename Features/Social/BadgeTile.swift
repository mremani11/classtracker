import SwiftUI
import ClassDomain

/// A badge as drawn on Me: a tilted, coloured, rounded square with a line icon.
struct BadgeTile: View {
    var kind: BadgeKind
    var size: CGFloat = 48
    var tilt: Double = 0

    var body: some View {
        let tone = BadgeTone.of(kind)
        icon
            .foregroundStyle(tone?.icon ?? Theme.onMissed)
            .frame(width: size, height: size)
            .background(tone?.fill ?? Theme.missed, in: RoundedRectangle(cornerRadius: size / 3, style: .continuous))
            .rotationEffect(.degrees(tilt))
    }

    /// The four drawn badges have their own icons; the others use the nearest SF Symbol line icon.
    @ViewBuilder
    private var icon: some View {
        switch kind {
        case .perfectWeek: SVGIcon.star.stroked(size: size / 2, lineWidth: 2.2)
        case .earlyBird: SVGIcon.sunrise.stroked(size: size / 2, lineWidth: 2.2)
        case .comeback: SVGIcon.comeback.stroked(size: size / 2, lineWidth: 2.2)
        case .gettingBetter: SVGIcon.trendUp.stroked(size: size / 2, lineWidth: 2.2)
        case .tenStreak: symbol("flame")
        case .fullTerm: symbol("graduationcap")
        case .eightAMWarrior: symbol("alarm")
        case .sleepInSpecialist: symbol("bed.double")
        case .fullMonth: symbol("calendar")
        case .photoStreak: symbol("camera")
        case .fullHouse: symbol("person.2")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: size * 0.42, weight: .semibold)).accessibilityHidden(true)
    }
}

/// A badge as a small sticker. Teasing ones (Sleep-in Specialist) are grey and tilted the other way.
struct BadgeSticker: View {
    var badge: ClassDomain.Badge
    var owner: String?

    var body: some View {
        let tone = BadgeTone.of(badge.kind)
        VStack(spacing: 4) {
            Image(systemName: BadgeCopy.symbol(badge.kind))
                .font(.figtree(.title3, .semibold))
                .foregroundStyle(tone?.icon ?? Theme.onMissed)
                .frame(width: 44, height: 44)
                .background(tone?.fill ?? Theme.missed, in: Circle())
            Text(BadgeCopy.title(badge.kind)).font(.figtree(.caption, .bold)).foregroundStyle(Theme.ink)
            if let owner { Text(owner).font(.figtree(.caption2, .semibold)).foregroundStyle(Theme.ink) }
            Text(BadgeCopy.subtitle(badge)).font(.figtree(.caption2)).foregroundStyle(Theme.inkMute)
        }
        .padding(8)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .rotationEffect(.degrees(badge.kind.isTeasing ? 2 : -2))
        .accessibilityElement(children: .combine)
        .accessibilityHint(BadgeCopy.blurb(badge.kind))
    }
}
