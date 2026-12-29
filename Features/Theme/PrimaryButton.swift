import SwiftUI

/// The primary button: a 52 pt apricot pill with brick text (Figtree 16 bold). Apricot means
/// "do this now", so use it for the one main action on a screen. It grows with the text size
/// (52 is the minimum height, never a fixed one). While it can't be used it's plain (`OffButton`).
///
///     Button("Post") { ... }.buttonStyle(PrimaryButtonStyle())
struct PrimaryButtonStyle: ButtonStyle {
    /// Stretch to the available width (the usual case) or hug the label.
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration, fullWidth: fullWidth)
    }
}

private struct PrimaryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let fullWidth: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? Theme.onAccent : OffButton.text)
            .tint(isEnabled ? Theme.onAccent : OffButton.text)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 52)
            .background(isEnabled ? Theme.accent : OffButton.fill, in: Capsule())
            .contentShape(Capsule())
            .pressed(configuration.isPressed)
    }
}

/// How a filled button looks while it can't be used: neutral, as apricot means "do this now", with words that can
/// still be read (4.5:1, `ThemeTests`). Never a paler version of the button itself.
enum OffButton {
    static let fill = Theme.raised
    static let text = Theme.inkMute
}
