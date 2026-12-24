import SwiftUI

/// For everything tappable that isn't a filled button (rows, cards, icons): it gives a little under the
/// finger. With Reduce Motion it only dims.
///
///     Button { ... } label: { ... }.buttonStyle(.pressable)
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.pressed(configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

extension View {
    /// How every button in Tendance looks while a finger is on it.
    func pressed(_ isPressed: Bool) -> some View { modifier(Pressed(isPressed: isPressed)) }
}

private struct Pressed: ViewModifier {
    var isPressed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isPressed ? 0.7 : 1)
            .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.easeOut(duration: isPressed ? 0.08 : 0.2), value: isPressed)
    }
}
