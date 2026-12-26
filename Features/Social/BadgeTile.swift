import SwiftUI
import ClassDomain

/// A badge as drawn on Me: a tilted, coloured, rounded square with a line icon, and "15×" on its corner when
/// it was earned more than once.
struct BadgeTile: View {
    var kind: BadgeKind
    var times: Int = 1
    var size: CGFloat = 48
    var tilt: Double = 0

    var body: some View {
        let tone = BadgeTone.of(kind)
        icon
            .foregroundStyle(tone?.icon ?? Theme.onMissed)
            .frame(width: size, height: size)
            .background(tone?.fill ?? Theme.missed, in: RoundedRectangle(cornerRadius: size / 3, style: .continuous))
            .rotationEffect(.degrees(tilt))
            .overlay(alignment: .topTrailing) {
                BadgeCount(times: times, size: 12)
                    .alignmentGuide(.trailing) { $0[.leading] + 14 }
                    .offset(y: -8)
            }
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
