import SwiftUI
import ClassDomain

/// White text on a photo.
enum PhotoText {
    /// Small text next to a title in plain white.
    static let soft = Color.white.opacity(PhotoContrast.softText)
}

/// The dark film behind text on a photo: just enough black that white text reads 4.5:1 on any photo, also
/// a pure white one (`PhotoContrast`), and faded out beyond the text. It follows the text, so it's right
/// for a long caption and for the largest text size too.
struct PhotoScrim: View {
    /// Where the text is.
    enum Edge { case top, bottom }

    var edge: Edge
    /// The faded part, included in the height.
    var fade: CGFloat = 80
    /// How dark it is behind the text, and at the photo's edge.
    var strength = PhotoContrast.scrim
    var atEdge = 0.78
    var color = Color.black

    var body: some View {
        GeometryReader { geo in
            let share = geo.size.height > 0 ? min(1, fade / geo.size.height) : 1
            LinearGradient(stops: Self.levels(fade: share, strength: strength, atEdge: atEdge).map {
                .init(color: color.opacity($0.alpha), location: $0.at)
            }, startPoint: edge == .bottom ? .top : .bottom, endPoint: edge == .bottom ? .bottom : .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// From the faded end (0) to the photo's edge (1).
    static func levels(fade: Double, strength: Double, atEdge: Double) -> [(at: Double, alpha: Double)] {
        [(0, 0), (0.25, 0.12), (0.5, 0.36), (0.75, 0.68), (1, 1)].map { (at: $0.0 * fade, alpha: $0.1 * strength) }
            + [(at: 1, alpha: max(strength, atEdge))]
    }

    /// How dark it is at `at` (0: the faded end, 1: the photo's edge).
    static func alpha(at position: Double, fade: Double, strength: Double = PhotoContrast.scrim, atEdge: Double = 0.78) -> Double {
        let levels = levels(fade: fade, strength: strength, atEdge: atEdge)
        guard let next = levels.firstIndex(where: { $0.at >= position }), next > 0 else { return levels[0].alpha }
        let a = levels[next - 1], b = levels[next]
        return b.at > a.at ? a.alpha + (b.alpha - a.alpha) * (position - a.at) / (b.at - a.at) : b.alpha
    }
}

extension View {
    /// Text on a photo: the film behind it, reaching from the photo's edge to `fade` points beyond the
    /// text. Put it on the text's whole block, padding to the edge included.
    func photoScrim(_ edge: PhotoScrim.Edge, fade: CGFloat = 80, strength: Double = PhotoContrast.scrim, atEdge: Double = 0.78,
                    color: Color = .black) -> some View {
        background {
            PhotoScrim(edge: edge, fade: fade, strength: strength, atEdge: atEdge, color: color)
                .padding(edge == .bottom ? .top : .bottom, -fade)
        }
    }

    /// Tells how high this view is, now and when it changes.
    func onHeight(_ action: @escaping (CGFloat) -> Void) -> some View {
        background {
            GeometryReader { geo in
                Color.clear.onChange(of: geo.size.height, initial: true) { _, height in action(height) }
            }
        }
    }
}

extension EnvironmentValues {
    /// Where the Crew names over the photo end, from the top of the screen. 0: no names.
    var crewNamesBottom: CGFloat {
        get { self[CrewNamesBottomKey.self] }
        set { self[CrewNamesBottomKey.self] = newValue }
    }
}

private struct CrewNamesBottomKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}
