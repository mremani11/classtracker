import SwiftUI

extension View {
    /// The one way back (`PlainIconButton`) on a page that keeps iOS's own title bar, instead of the system's button,
    /// which is a round one of glass from iOS 26 on. Put it on the page where it's pushed, not on one that is also the
    /// first of a sheet. The swipe from the edge keeps working. With unsaved changes `asksBeforeLeaving` takes over.
    func plainBack() -> some View { modifier(PlainBack()) }
}

extension EnvironmentValues {
    /// The page has the arrow of `plainBack`: the system's button stays away, whatever is on the page.
    var hasPlainBack: Bool {
        get { self[HasPlainBackKey.self] }
        set { self[HasPlainBackKey.self] = newValue }
    }
}

private struct HasPlainBackKey: EnvironmentKey {
    static let defaultValue = false
}

/// Leaving would lose something: the page's own Cancel, which asks first, is in the arrow's place.
struct AsksOnTheWayBack: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct PlainBack: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @State private var asks = false

    func body(content: Content) -> some View {
        withArrow(
            content
                .environment(\.hasPlainBack, true)
                // Through the binding: this closure isn't on the main actor for the compiler.
                .onPreferenceChange(AsksOnTheWayBack.self) { [binding = $asks] value in binding.wrappedValue = value }
                .navigationBarBackButtonHidden(true)
                .background(SwipeBack(isOn: !asks))
        )
    }

    /// iOS 26 puts a bar button on a round of glass, unless told not to. The check is around the whole bar, not in it.
    @ViewBuilder
    private func withArrow(_ page: some View) -> some View {
        if #available(iOS 26.0, *) {
            page.toolbar {
                if !asks { ToolbarItem(placement: .topBarLeading) { arrow }.sharedBackgroundVisibility(.hidden) }
            }
        } else {
            page.toolbar {
                if !asks { ToolbarItem(placement: .topBarLeading) { arrow } }
            }
        }
    }

    private var arrow: some View {
        PlainIconButton(icon: .back, label: "Back", color: Theme.ink) { dismiss() }
    }
}
