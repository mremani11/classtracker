import SwiftUI
import ClassDomain

/// The badge icons, on the mockups' 24 × 24 grid (`PickShelf.html`; stroke them, don't fill). The star,
/// sunrise, arrow, line, calendar, camera and people are drawn there; the flame, clock, cap and z's are
/// ours in the same style.
struct BadgeIcon: Shape {
    var kind: BadgeKind

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        return Self.unit(kind).applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                                          tx: rect.midX - 12 * scale, ty: rect.midY - 12 * scale))
    }

    static func unit(_ kind: BadgeKind) -> Path {
        var p = Path()
        switch kind {
        case .perfectWeek:
            line(&p, [(12, 3), (14.7, 8.8), (21, 9.5), (16.3, 13.8), (17.6, 20),
                      (12, 16.9), (6.4, 20), (7.7, 13.8), (3, 9.5), (9.3, 8.8)])
            p.closeSubpath()
        case .earlyBird:
            line(&p, [(3, 18), (21, 18)])
            arc(&p, 12, 18, 6, 180, 360)
            line(&p, [(12, 5), (12, 8)])
            line(&p, [(4.5, 9.5), (6.5, 11)])
            line(&p, [(19.5, 9.5), (17.5, 11)])
        case .comeback:
            line(&p, [(9, 7), (4, 12), (9, 17)])
            line(&p, [(4, 12), (14, 12)])
            arc(&p, 14, 17, 5, -90, 90)
            line(&p, [(14, 22), (12, 22)])
        case .gettingBetter:
            line(&p, [(3, 17), (9, 11), (13, 15), (21, 7)])
            line(&p, [(15, 7), (21, 7), (21, 13)])
        case .fullMonth:
            line(&p, [(5, 4), (19, 4), (19, 20), (5, 20)])
            p.closeSubpath()
            line(&p, [(5, 9), (19, 9)])
        case .photoStreak:
            line(&p, [(4, 8), (7, 8), (8.5, 5.5), (15.5, 5.5), (17, 8), (20, 8), (20, 19), (4, 19)])
            p.closeSubpath()
            arc(&p, 12, 13.5, 3, 0, 360)
        case .fullHouse:
            arc(&p, 9, 9, 3.5, 0, 360)
            curve(&p, from: (3, 19), [Part((3.8, 15.8), (6.2, 14), (9, 14)), Part((11.8, 14), (14.2, 15.8), (15, 19))])
            curve(&p, from: (15, 14.5), [Part((17.6, 14.5), (19.6, 16), (20.4, 19))])
        case .tenStreak:
            curve(&p, from: (12, 3), [Part((12.8, 7), (17.5, 9), (17.5, 14.5)), Part((17.5, 17.6), (15, 20), (12, 20)),
                                      Part((9, 20), (6.5, 17.6), (6.5, 14.5)), Part((6.5, 12.3), (7.6, 10.6), (8.8, 9.4)),
                                      Part((9, 11), (9.8, 11.8), (10.8, 12)), Part((10, 8.8), (10.5, 5.4), (12, 3))])
            p.closeSubpath()
        case .eightAMWarrior:
            arc(&p, 12, 13, 7, 0, 360)
            line(&p, [(12, 9), (12, 13), (14.8, 14.8)])
            line(&p, [(3.5, 6.8), (6.3, 4.2)])
            line(&p, [(20.5, 6.8), (17.7, 4.2)])
        case .fullTerm:
            line(&p, [(2.5, 9.5), (12, 5), (21.5, 9.5), (12, 14)])
            p.closeSubpath()
            curve(&p, from: (6.5, 11.6), [Part((6.5, 13), (6.5, 14.5), (6.5, 16)), Part((8.2, 17.6), (10, 18.2), (12, 18.2)),
                                          Part((14, 18.2), (15.8, 17.6), (17.5, 16)), Part((17.5, 14.5), (17.5, 13), (17.5, 11.6))])
        case .sleepInSpecialist:
            line(&p, [(4, 5.5), (11, 5.5), (4, 13.5), (11, 13.5)])
            line(&p, [(14.5, 12), (20, 12), (14.5, 18.5), (20, 18.5)])
        }
        return p
    }

    private typealias XY = (x: CGFloat, y: CGFloat)

    /// One curve: two control points and the end.
    private struct Part {
        var c1: XY
        var c2: XY
        var end: XY

        init(_ c1: XY, _ c2: XY, _ end: XY) {
            self.c1 = c1
            self.c2 = c2
            self.end = end
        }
    }

    private static func line(_ p: inout Path, _ points: [XY]) {
        p.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
    }

    private static func curve(_ p: inout Path, from start: XY, _ parts: [Part]) {
        p.move(to: CGPoint(x: start.x, y: start.y))
        for part in parts {
            p.addCurve(to: CGPoint(x: part.end.x, y: part.end.y), control1: CGPoint(x: part.c1.x, y: part.c1.y),
                       control2: CGPoint(x: part.c2.x, y: part.c2.y))
        }
    }

    /// Part of a circle in short lines, clockwise on screen, so there's no direction to get wrong.
    private static func arc(_ p: inout Path, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ from: CGFloat, _ to: CGFloat) {
        let steps = 48
        let points: [CGPoint] = (0...steps).map { i in
            let a: CGFloat = (from + (to - from) * CGFloat(i) / CGFloat(steps)) * .pi / 180
            return CGPoint(x: x + r * cos(a), y: y + r * sin(a))
        }
        p.addLines(points)
    }
}

/// A badge: a very rounded square in its colour with a dark icon. Teasing ones are grey. VoiceOver:
/// label it where you use it.
struct BadgeSquare: View {
    var kind: BadgeKind
    var size: CGFloat
    /// Nil: the badge's own colour.
    var fill: Color? = nil
    var icon: Color? = nil
    /// Drawn inside `size`. Nil: none.
    var border: Color? = nil
    var borderWidth: CGFloat = 4

    /// Corner radius ÷ size, as drawn at every size (76 → 25, 54 → 18, 230 → 78).
    static let cornerRatio: CGFloat = 0.335

    static func fill(_ kind: BadgeKind) -> Color { BadgeTone.of(kind)?.fill ?? Theme.missed }
    /// Icon colour on the shelf and on pictures; teasing ones get the grey pair.
    static func icon(_ kind: BadgeKind) -> Color {
        BadgeTone.of(kind) == nil ? Theme.onMissed : Printed.hex(0x1A120C)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * Self.cornerRatio)
        ZStack {
            shape.fill(fill ?? Self.fill(kind))
            if let border { shape.strokeBorder(border, lineWidth: borderWidth) }
            BadgeIcon(kind: kind)
                .stroke(icon ?? Self.icon(kind),
                        style: StrokeStyle(lineWidth: size * 0.51 / 24 * 2.1, lineCap: .round, lineJoin: .round))
                .frame(width: size * 0.51, height: size * 0.51)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// "15×" on the corner of a badge. Nothing for one earned once. VoiceOver: `BadgeWords.spoken` where it's used.
struct BadgeCount: View {
    var times: Int
    /// The text's size: 15 on the shelf, 12 on the small tiles.
    var size: CGFloat = 15
    /// The thin edge around it: the colour behind the badge.
    var edge: Color = Theme.background

    var body: some View {
        if let text = BadgeWords.count(times) {
            Text(text)
                .font(.figtree(size: size, .bold, relativeTo: .footnote))
                .monospacedDigit()
                .foregroundStyle(Theme.background)
                .padding(.horizontal, size * 0.45)
                .padding(.vertical, size * 0.12)
                .background(Theme.ink, in: Capsule())
                .padding(2)
                .background(edge, in: Capsule())
                .fixedSize()
                // Bigger than this it would hide the badge.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .accessibilityHidden(true)
        }
    }
}

/// A badge still to get: the same shape as a dashed outline.
struct MissingBadgeSquare: View {
    var kind: BadgeKind
    var size: CGFloat = 54

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * BadgeSquare.cornerRatio)
                .strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
            BadgeIcon(kind: kind)
                .stroke(Theme.inkMute, style: StrokeStyle(lineWidth: size * 0.52 / 24 * 2, lineCap: .round, lineJoin: .round))
                .frame(width: size * 0.52, height: size * 0.52)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A badge stuck on a photo that fills its view (`FeedItem.badge`, `.shownBadgePosition`): put it in an
/// overlay of the photo. `photoSize`: the photo's own size, so the badge sits on the same spot of the
/// photo however it's cropped (nil: not loaded, 3:4 assumed).
struct BadgeOnPhoto: View {
    var kind: BadgeKind
    var position: BadgePosition
    var photoSize: CGSize?
    /// 128 on a full screen photo, as drawn.
    var size: CGFloat = 128
    /// Where the selfie is, in this view: a badge that would cover it goes just below.
    var clearOf: CGRect? = nil
    /// This much of the photo's upper edge has the names and buttons on it, and this much of its lower edge
    /// is behind something else: the badge stays between them.
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    /// The room it needs, tilted, as a part of its size: the same as while dragging it (`PlaceBadgeView`).
    private static let room = 144.0 / 128

    var body: some View {
        GeometryReader { geo in
            let fill = PhotoPlacement(photo: photoSize, in: geo.size)
            BadgeSquare(kind: kind, size: size, icon: BadgeTone.of(kind)?.icon, border: .white, borderWidth: size * 6 / 128)
                .rotationEffect(.degrees(10))
                .position(fill.keepingInside(fill.point(position), size: Double(size) * Self.room, top: Double(top), bottom: Double(bottom),
                                             clearOf: clearOf))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(BadgeWords.title(kind)) badge")
    }
}
