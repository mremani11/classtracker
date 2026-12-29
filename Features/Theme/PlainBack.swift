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
        content
            .environment(\.hasPlainBack, true)
            .onPreferenceChange(AsksOnTheWayBack.self) { asks = $0 }
            .navigationBarBackButtonHidden(true)
            .toolbar {
                if !asks {
                    if #available(iOS 26.0, *) {
                        ToolbarItem(placement: .topBarLeading) { arrow }.sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) { arrow }
                    }
                }
            }
            .background(SwipeBack(isOn: !asks))
    }

    private var arrow: some View {
        PlainIconButton(icon: .back, label: "Back", color: Theme.ink) { dismiss() }
    }
}
