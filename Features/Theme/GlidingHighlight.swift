import SwiftUI

/// What is picked in a row of names or choices: the highlight is one shape that glides from one to the other,
/// in step with the finger when a swipe moves it.
struct Picked: Equatable {
    var id: String?
    /// While a finger or a tap moves it: where it goes, and how far it is (0…1).
    var next: String?
    var part: CGFloat = 0

    /// How much this one is the picked one, 0…1.
    func share(_ id: String) -> CGFloat {
        guard let next, next != self.id else { return id == self.id ? 1 : 0 }
        return id == self.id ? 1 - part : (id == next ? part : 0)
    }

    /// Where the highlight is, between the two frames.
    func frame(_ spots: [String: CGRect]) -> CGRect? {
        guard let from = id.flatMap({ spots[$0] }) else { return nil }
        guard let to = next.flatMap({ spots[$0] }) else { return from }
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * part }
        return CGRect(x: between(from.minX, to.minX), y: between(from.minY, to.minY),
                      width: between(from.width, to.width), height: between(from.height, to.height))
    }

    static func glide(reduceMotion: Bool) -> Animation { reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.28) }
}

extension View {
    /// On each name or choice in the row.
    func pickSpot(_ id: String) -> some View {
        anchorPreference(key: PickSpots.self, value: .bounds) { [id: $0] }
    }

    /// On the row: a short line under the picked name, `bottom` points above its lower edge.
    func pickedLine(_ picked: Picked, color: Color, bottom: CGFloat) -> some View {
        modifier(PickedMark(picked: picked, isBehind: false) { frame in
            Capsule().fill(color).frame(width: 20, height: 3).position(x: frame.midX, y: frame.maxY - bottom - 1.5)
        })
    }

    /// On the row: the picked choice is filled. `others`: what the rest is filled with, under it.
    func pickedCapsule(_ picked: Picked, color: Color, others: Color = .clear) -> some View {
        modifier(PickedMark(picked: picked, isBehind: true, others: others) { frame in
            Capsule().fill(color).frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
        })
    }
}

private struct PickSpots: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct PickedMark<Mark: View>: ViewModifier {
    var picked: Picked
    var isBehind: Bool
    var others = Color.clear
    @ViewBuilder var mark: (CGRect) -> Mark

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .backgroundPreferenceValue(PickSpots.self) { spots in if isBehind { marks(spots) } }
            .overlayPreferenceValue(PickSpots.self) { spots in if !isBehind { marks(spots) } }
            .animation(Picked.glide(reduceMotion: reduceMotion), value: picked.id)
    }

    private func marks(_ spots: [String: Anchor<CGRect>]) -> some View {
        GeometryReader { geo in
            let frames = spots.mapValues { geo[$0] }
            if isBehind {
                ForEach(frames.keys.sorted(), id: \.self) { id in
                    if let frame = frames[id] {
                        Capsule().fill(others).frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
                    }
                }
            }
            if reduceMotion {
                // It fades from one to the other.
                ForEach(frames.keys.sorted(), id: \.self) { id in
                    if let frame = frames[id] { mark(frame).opacity(picked.share(id)) }
                }
            } else if let frame = picked.frame(frames) {
                mark(frame)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
