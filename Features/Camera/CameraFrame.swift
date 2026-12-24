import SwiftUI

/// The camera screen's upper part, the same before and after the shot (docs/design/source/PickCam.html):
/// the photo to the edges with 34 pt bottom corners, the class name on it, the selfie top right, and
/// room for something at the bottom (the caption). Always dark: it's text on a photo.
struct CameraFrame<Photo: View, Selfie: View, Bottom: View>: View {
    var className: String
    var note: CameraNote
    /// From the top of the screen to the class name.
    var topInset: CGFloat
    var leading: CameraLeadingButton
    @ViewBuilder var photo: Photo
    @ViewBuilder var selfie: Selfie
    @ViewBuilder var bottom: Bottom

    /// 60% black at the top, clear in the middle, 82% at the bottom.
    private static var scrim: LinearGradient {
        LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0),
                               .init(color: .black.opacity(0), location: 0.28),
                               .init(color: .black.opacity(0), location: 0.48),
                               .init(color: .black.opacity(0.82), location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        // The text takes part in sizing: with a very large text size the frame grows instead of clipping it.
        ZStack(alignment: .top) {
            Color.black
                .overlay { photo }
                .overlay { Self.scrim.allowsHitTesting(false) }
                .clipped()
            VStack(spacing: 0) {
                header
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    selfie
                }
                .padding(.top, 18)
                .padding(.trailing, 16)
                Spacer(minLength: 16)
                bottom
            }
            .padding(.top, topInset)
        }
        .foregroundStyle(.white)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: PhotoHeader<EmptyView, EmptyView>.cornerRadius,
                                          bottomTrailingRadius: PhotoHeader<EmptyView, EmptyView>.cornerRadius,
                                          style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 2) {
                Text(className)
                    .titleFont(size: 20, relativeTo: .title3)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 5) {
                    if let icon = note.icon {
                        Image(systemName: icon).fontWeight(.bold).accessibilityHidden(true)
                    }
                    Text(note.text).accessibilityIdentifier("camera.note")
                }
                .font(.figtree(.footnote))
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 60)
            Button(action: leading.action) {
                Image(systemName: leading.icon)
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(leading.label)
            .padding(.leading, 10)
        }
    }
}

/// The line under the class name.
struct CameraNote: Equatable {
    var text: String
    var icon: String?

    static let counts = CameraNote(text: "This counts as going", icon: "checkmark")
    static let selfieNext = CameraNote(text: "Now your selfie", icon: nil)
    static let saving = CameraNote(text: "Saving…", icon: nil)
}

struct CameraLeadingButton {
    var icon: String
    var label: String
    var action: () -> Void

    static func close(_ label: String = "Close camera", _ action: @escaping () -> Void) -> CameraLeadingButton {
        CameraLeadingButton(icon: "xmark", label: label, action: action)
    }

    static func retake(_ action: @escaping () -> Void) -> CameraLeadingButton {
        CameraLeadingButton(icon: "chevron.left", label: "Retake photo", action: action)
    }
}

/// When there is nothing to photograph with: one sentence, what it means, and one button that helps. On
/// the normal background, in light and dark.
struct CameraMessage<Action: View>: View {
    var title: String
    var detail: String
    var close: () -> Void
    @ViewBuilder var action: Action

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 12) {
                    Text(title).titleFont(.title2).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text(detail).font(.figtree(.body)).foregroundStyle(Theme.inkSoft)
                    action.padding(.top, 12)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .padding(.vertical, 48)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Theme.background.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Close camera")
            .padding(.leading, 10)
        }
    }
}
