import SwiftUI
import UIKit
import ClassDomain

/// A drawn signature as a line, fitted into any box. The points are stored as parts of the signing
/// box (0 to 1), so a signature keeps its shape in every box as wide as it's high times `aspect`.
struct SignatureInk: Shape {
    var strokes: [[SignatureStrokes.Point]]

    /// Width ÷ height of the signing box (298 × 88 in the mockup). Draw signatures in this shape too.
    static let aspect: CGFloat = 298.0 / 88.0

    /// Pen width for a box this wide, about what 66 pt handwriting has in the mockup.
    static func pen(width: CGFloat) -> CGFloat { max(1.6, width * 0.013) }

    static func style(width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: pen(width: width), lineCap: .round, lineJoin: .round)
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for stroke in strokes {
            let points = stroke.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) }
            guard let first = points.first, let last = points.last else { continue }
            path.move(to: first)
            if points.count < 3 {
                // A tap is a dot: a line too short to see, with round ends.
                path.addLine(to: CGPoint(x: last.x + 0.1, y: last.y))
                continue
            }
            // Smooth: curves between the middles of neighbouring points.
            for i in 1..<(points.count - 1) {
                let middle = CGPoint(x: (points[i].x + points[i + 1].x) / 2, y: (points[i].y + points[i + 1].y) / 2)
                path.addQuadCurve(to: middle, control: points[i])
            }
            path.addLine(to: last)
        }
        return path
    }
}

/// Where I sign with a finger. Points come out as parts of the box. It takes the touch at once, so it
/// also works on a page that scrolls and on tilted paper. A tap or a smudge leaves nothing behind
/// (`SignatureStrokes.isSignature`): a signature is for good, so it never happens by accident.
struct SignatureTouchArea: UIViewRepresentable {
    @Binding var strokes: [[SignatureStrokes.Point]]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let finger = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.draw(_:)))
        finger.minimumPressDuration = 0
        finger.allowableMovement = .greatestFiniteMagnitude
        view.addGestureRecognizer(finger)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject {
        var parent: SignatureTouchArea
        private var last: CGPoint = .zero

        init(_ parent: SignatureTouchArea) { self.parent = parent }

        @MainActor @objc func draw(_ finger: UILongPressGestureRecognizer) {
            guard let view = finger.view, view.bounds.width > 0, view.bounds.height > 0 else { return }
            let here = finger.location(in: view)
            let point = SignatureStrokes.Point(x: Double(here.x / view.bounds.width), y: Double(here.y / view.bounds.height))
            switch finger.state {
            case .began:
                parent.strokes.append([point])
                last = here
            case .changed:
                guard !parent.strokes.isEmpty, hypot(here.x - last.x, here.y - last.y) >= 1.5 else { return }
                parent.strokes[parent.strokes.count - 1].append(point)
                last = here
            case .ended, .cancelled, .failed:
                if !SignatureStrokes.isSignature(parent.strokes) { parent.strokes = [] }
            default:
                break
            }
        }
    }
}

/// The "Sign here with your finger" box on the bet: a tinted box with a red line; once there's ink the
/// tint and the words go. `usesName`: signed with my name instead of a drawing (VoiceOver).
struct SignHereBox: View {
    @Binding var strokes: [[SignatureStrokes.Point]]
    @Binding var usesName: Bool
    var name: String

    private var isEmpty: Bool { strokes.isEmpty && !usesName }

    var body: some View {
        Color.clear
            .aspectRatio(SignatureInk.aspect, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ZStack(alignment: .bottomLeading) {
                        if isEmpty { Printed.signBox }
                        if isEmpty {
                            Text("Sign here with your finger")
                                .font(.figtree(.callout, .semibold))
                                .foregroundStyle(Printed.signHere)
                                .minimumScaleFactor(0.7)
                                .padding(.leading, 6)
                                .padding(.bottom, 10)
                        }
                        if usesName {
                            WrittenName(name: name, size: 66).padding(.leading, 6)
                        } else {
                            SignatureInk(strokes: strokes)
                                .stroke(Theme.Bet.pen, style: SignatureInk.style(width: geo.size.width))
                        }
                        if !usesName { SignatureTouchArea(strokes: $strokes) }
                    }
                }
            }
            .overlay(alignment: .bottom) { Printed.mySignatureLine.frame(height: 2) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isEmpty ? "Sign here with your finger" : "Your signature")
            .accessibilityValue(usesName ? name : (strokes.isEmpty ? "Empty" : "Drawn"))
            .accessibilityAddTraits(.allowsDirectInteraction)
            .accessibilityAction(named: "Sign with my name") {
                strokes = []
                usesName = true
            }
            .accessibilityAction(named: "Clear") {
                strokes = []
                usesName = false
            }
    }
}

/// A name in handwriting, slightly tilted, the same way every time: how a signature without a drawing
/// is shown.
struct WrittenName: View {
    var name: String
    var size: CGFloat = 42

    var body: some View {
        let tilt = Double(StableHash.value(name) % 9) - 4
        Text(name)
            .font(.handwriting(size: size))
            .foregroundStyle(Theme.Bet.pen)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .unclippedHandwriting()
            .rotationEffect(.degrees(tilt), anchor: .leading)
    }
}
