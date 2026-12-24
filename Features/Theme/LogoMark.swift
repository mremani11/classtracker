import SwiftUI

/// The Tendance mark from `docs/design/brand/mark.svg`: a dot and a tall bar (a "d", and a person
/// with their hand up). One colour only: brick on apricot or cream, apricot on dark. Never mirror
/// it, rotate it, or place two facing each other.
///
/// Drawn in the SVG's own coordinates (viewBox 42 23 157 207) and scaled to fit, centred. The
/// arcs are sampled into short lines, so there's no arc-direction guesswork.
struct LogoMark: Shape {
    /// The seat (`Features/Joining/Seat.swift`) draws the bar alone, with a person in place of the dot.
    enum Part { case whole, bar }

    var part = Part.whole

    private static let viewBox = CGRect(x: 42, y: 23, width: 157, height: 207)
    /// Width ÷ height of the mark.
    static let aspectRatio: CGFloat = 157.0 / 207.0
    /// The dot's side and top edge, as parts of the mark's width and height. Its left edge is the mark's.
    static let dotSide: CGFloat = 120.0 / 157.0
    static let dotTop: CGFloat = 87.0 / 207.0

    func path(in rect: CGRect) -> Path {
        let box = Self.viewBox
        let scale = min(rect.width / box.width, rect.height / box.height)
        let dx = rect.midX - box.midX * scale
        let dy = rect.midY - box.midY * scale
        let map: (CGPoint) -> CGPoint = { CGPoint(x: $0.x * scale + dx, y: $0.y * scale + dy) }

        var path = Path()
        // The bar: up the left side, round over the top, down the right side, round under the
        // bottom, then back up along the curve that keeps a 13-unit gap around the dot.
        path.move(to: map(CGPoint(x: 157, y: 122)))
        path.addLine(to: map(CGPoint(x: 157, y: 44)))
        Self.addArc(&path, center: CGPoint(x: 178, y: 44), radius: 21,
                    from: CGPoint(x: 157, y: 44), to: CGPoint(x: 199, y: 44), increasing: true, map: map)
        path.addLine(to: map(CGPoint(x: 199, y: 208)))
        Self.addArc(&path, center: CGPoint(x: 178, y: 208), radius: 21,
                    from: CGPoint(x: 199, y: 208), to: CGPoint(x: 158.6, y: 216.1), increasing: true, map: map)
        Self.addArc(&path, center: CGPoint(x: 102, y: 170), radius: 73,
                    from: CGPoint(x: 158.6, y: 216.1), to: CGPoint(x: 157, y: 122), increasing: false, map: map)
        path.closeSubpath()
        if part == .bar { return path }

        // The dot.
        let dotTopLeft = map(CGPoint(x: 42, y: 110))
        path.addEllipse(in: CGRect(x: dotTopLeft.x, y: dotTopLeft.y, width: 120 * scale, height: 120 * scale))
        return path
    }

    /// Adds points along a circle from `start` to `end` (both on the circle), in y-down
    /// coordinates. `increasing` = the angle grows (clockwise on screen).
    private static func addArc(_ path: inout Path, center: CGPoint, radius: CGFloat,
                               from start: CGPoint, to end: CGPoint, increasing: Bool,
                               map: (CGPoint) -> CGPoint) {
        let a0 = atan2(start.y - center.y, start.x - center.x)
        var a1 = atan2(end.y - center.y, end.x - center.x)
        if increasing {
            while a1 <= a0 { a1 += 2 * .pi }
        } else {
            while a1 >= a0 { a1 -= 2 * .pi }
        }
        let steps = 32
        for i in 1...steps {
            let a = a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps)
            path.addLine(to: map(CGPoint(x: center.x + radius * cos(a), y: center.y + radius * sin(a))))
        }
    }
}

/// The mark with the name in lowercase Bricolage Grotesque 600: **tendance**.
struct Wordmark: View {
    var height: CGFloat = 22
    var color: Color = Theme.ink

    var body: some View {
        HStack(alignment: .center, spacing: height * 0.3) {
            LogoMark()
                .fill(color)
                .frame(width: height * LogoMark.aspectRatio, height: height)
            Text("tendance")
                .titleFont(size: height * 1.1, relativeTo: .headline)
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tendance")
    }
}
