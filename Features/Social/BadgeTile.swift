import SwiftUI
import ClassDomain

/// A badge as a small tile, on Me: the same drawing as on the shelf and on pictures (`BadgeSquare`), tilted, and
/// "15×" on its corner when it was earned more than once.
struct BadgeTile: View {
    var kind: BadgeKind
    var times: Int = 1
    var size: CGFloat = 48
    var tilt: Double = 0

    var body: some View {
        BadgeSquare(kind: kind, size: size)
            .rotationEffect(.degrees(tilt))
            .overlay(alignment: .topTrailing) {
                BadgeCount(times: times, size: 12)
                    .alignmentGuide(.trailing) { $0[.leading] + 14 }
                    .offset(y: -8)
            }
    }
}
