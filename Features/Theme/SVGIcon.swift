import SwiftUI

/// A line icon from the mockups, drawn from its SVG path data (24 × 24 viewBox), so tab bar, camera
/// and badge icons are the designed ones. Stroke it: `SVGIcon.home.stroked(size: 24, lineWidth: 2)`.
struct SVGIcon: Shape {
    /// The `d` attribute. Commands used by the mockups: M L H V C S A Z and their relative forms.
    let d: String
    static let viewBox: CGFloat = 24

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / Self.viewBox
        let move = CGAffineTransform(translationX: rect.midX - Self.viewBox / 2 * scale,
                                     y: rect.midY - Self.viewBox / 2 * scale)
        return SVGPathData.path(d).applying(CGAffineTransform(scaleX: scale, y: scale).concatenating(move))
    }

    /// The icon in the current foreground style. `lineWidth` is in the icon's own 24-point grid, as in
    /// the mockups' `stroke-width`.
    func stroked(size: CGFloat, lineWidth: CGFloat = 2, round: Bool = true) -> some View {
        stroke(style: StrokeStyle(lineWidth: lineWidth * size / Self.viewBox, lineCap: round ? .round : .butt,
                                  lineJoin: round ? .round : .miter))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    // The tab bar (every screen's source has them).
    static let home = SVGIcon(d: "M3 11l9-7 9 7v9h-6v-6H9v6H3z")
    static let board = SVGIcon(d: "M4 20V12h4v8M10 20V6h4v14M16 20v-6h4v6")
    static let me = SVGIcon(d: "M12 4a4 4 0 1 1 0 8a4 4 0 1 1 0-8M4 21c1-4 4-6 8-6s7 2 8 6")
    // PickHome, PickMe, PickComments.
    static let camera = SVGIcon(d: "M4 8h3l2-3h6l2 3h3v11H4zM12 9.5a3.5 3.5 0 1 1 0 7a3.5 3.5 0 1 1 0-7")
    static let settings = SVGIcon(d: "M4 7h9M19 7h1M4 17h1M11 17h9M16 4.4a2.6 2.6 0 1 1 0 5.2a2.6 2.6 0 1 1 0-5.2M8 14.4a2.6 2.6 0 1 1 0 5.2a2.6 2.6 0 1 1 0-5.2")
    static let calendar = SVGIcon(d: "M4 6h16v14H4zM4 10.5h16M8.5 3.5V7M15.5 3.5V7")
    static let star = SVGIcon(d: "M12 3L14.7 8.6L20.8 9.4L16.3 13.7L17.4 19.8L12 16.9L6.6 19.8L7.7 13.7L3.2 9.4L9.3 8.6z")
    static let book = SVGIcon(d: "M12 6c-2-1.5-5-2-8-2v14c3 0 6 .5 8 2c2-1.5 5-2 8-2V4c-3 0-6 .5-8 2zM12 6v14")
    static let chevronLeft = SVGIcon(d: "M15 5l-7 7 7 7")
    static let chevronRight = SVGIcon(d: "M9 5l7 7-7 7")
    static let chevronDown = SVGIcon(d: "M6 9l6 6 6-6")
    static let close = SVGIcon(d: "M6 6l12 12M18 6L6 18")
    static let plus = SVGIcon(d: "M12 5v14M5 12h14")
    static let arrowUp = SVGIcon(d: "M12 19V5M6 11l6-6 6 6")
    static let lock = SVGIcon(d: "M5 11h14v10H5zM8 11V8a4 4 0 0 1 8 0v3")
    // Settings: a sun coming up, a check, a note and three dots.
    static let reminders = SVGIcon(d: "M4 18h16M7 18a5 5 0 0 1 10 0M12 5v4M4.5 10.5l2 1.6M19.5 10.5l-2 1.6")
    static let location = SVGIcon(d: "M5 12.5l4.5 4.5L19 7.5")
    static let songs = SVGIcon(d: "M9 18V6l10-2v12M6.5 15.5a2.5 2.5 0 1 1 0 5a2.5 2.5 0 1 1 0-5M16.5 13.5a2.5 2.5 0 1 1 0 5a2.5 2.5 0 1 1 0-5")
    static let more = SVGIcon(d: "M5 12h.1M12 12h.1M19 12h.1")
}

/// Turns SVG path data into a `Path`, in the data's own coordinates (y down, like SwiftUI). Arcs are
/// drawn as short lines, without rotation: enough for the icons above, and nothing to get wrong about
/// arc directions.
enum SVGPathData {
    static func path(_ d: String) -> Path {
        var path = Path()
        var scanner = Scanner(d)
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?
        var command: Character = " "

        while let next = scanner.nextCommand(previous: command) {
            command = next
            let relative = command.isLowercase
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }
            var control: CGPoint?
            switch Character(command.lowercased()) {
            case "m":
                current = point(scanner.number(), scanner.number())
                start = current
                path.move(to: current)
                command = relative ? "l" : "L"   // more pairs after a move are lines
            case "l":
                current = point(scanner.number(), scanner.number())
                path.addLine(to: current)
            case "h":
                let x = scanner.number()
                current.x = relative ? current.x + x : x
                path.addLine(to: current)
            case "v":
                let y = scanner.number()
                current.y = relative ? current.y + y : y
                path.addLine(to: current)
            case "c":
                let c1 = point(scanner.number(), scanner.number())
                let c2 = point(scanner.number(), scanner.number())
                let end = point(scanner.number(), scanner.number())
                path.addCurve(to: end, control1: c1, control2: c2)
                control = c2
                current = end
            case "s":
                let c1 = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let c2 = point(scanner.number(), scanner.number())
                let end = point(scanner.number(), scanner.number())
                path.addCurve(to: end, control1: c1, control2: c2)
                control = c2
                current = end
            case "a":
                let rx = scanner.number(), ry = scanner.number()
                _ = scanner.number()   // rotation: always 0 here
                let large = scanner.number() != 0, sweep = scanner.number() != 0
                let end = point(scanner.number(), scanner.number())
                addArc(&path, from: current, to: end, rx: rx, ry: ry, large: large, sweep: sweep)
                current = end
            case "z":
                path.closeSubpath()
                current = start
            default:
                return path
            }
            lastControl = control
        }
        return path
    }

    /// The SVG "endpoint to centre" conversion, then points along the ellipse.
    private static func addArc(_ path: inout Path, from a: CGPoint, to b: CGPoint, rx: CGFloat, ry: CGFloat,
                               large: Bool, sweep: Bool) {
        guard rx > 0, ry > 0, a != b else {
            path.addLine(to: b)
            return
        }
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let grow = max(1, (dx * dx / (rx * rx) + dy * dy / (ry * ry)).squareRoot())
        let rx = rx * grow, ry = ry * grow
        let below = rx * rx * dy * dy + ry * ry * dx * dx
        let factor = (large == sweep ? -1 : 1) * max(0, (rx * rx * ry * ry - below) / below).squareRoot()
        let cx = factor * rx * dy / ry, cy = -factor * ry * dx / rx
        let center = CGPoint(x: cx + (a.x + b.x) / 2, y: cy + (a.y + b.y) / 2)
        let from = atan2((dy - cy) / ry, (dx - cx) / rx)
        var turn = atan2((-dy - cy) / ry, (-dx - cx) / rx) - from
        if sweep, turn < 0 { turn += 2 * .pi }
        if !sweep, turn > 0 { turn -= 2 * .pi }
        let steps = 28
        for i in 1..<steps {
            let angle = from + turn * CGFloat(i) / CGFloat(steps)
            path.addLine(to: CGPoint(x: center.x + rx * cos(angle), y: center.y + ry * sin(angle)))
        }
        path.addLine(to: b)
    }

    private struct Scanner {
        private let characters: [Character]
        private var index = 0

        init(_ d: String) { characters = Array(d) }

        private mutating func skipSeparators() {
            while index < characters.count, characters[index] == " " || characters[index] == "," { index += 1 }
        }

        /// The next command letter, or the previous one again when more numbers follow. Nil at the end.
        mutating func nextCommand(previous: Character) -> Character? {
            skipSeparators()
            guard index < characters.count else { return nil }
            let c = characters[index]
            if c.isLetter {
                index += 1
                return c
            }
            return previous.isLetter && previous != "z" && previous != "Z" ? previous : nil
        }

        /// One number: "-3.2", ".8", and "1.8.5" as two.
        mutating func number() -> CGFloat {
            skipSeparators()
            var text = ""
            var hasDot = false
            while index < characters.count {
                let c = characters[index]
                if c == "-" || c == "+" {
                    if !text.isEmpty { break }
                } else if c == "." {
                    if hasDot { break }
                    hasDot = true
                } else if !c.isNumber {
                    break
                }
                text.append(c)
                index += 1
            }
            return CGFloat(Double(text) ?? 0)
        }
    }
}
