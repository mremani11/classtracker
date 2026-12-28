import SwiftUI

/// The frame of every joining screen: what it says on top, its buttons at the bottom. The buttons stay above
/// the keyboard, and with large text or a small phone the rest scrolls under them.
struct JoinPage<Content: View, Buttons: View>: View {
    /// Nil: no way back, no arrow.
    var back: (() -> Void)?
    var backLabel = "Back"
    /// The quiet way out at the top right.
    var skip: JoinSkip?
    /// Keeps the room of the top row when nothing is in it, so the page doesn't jump.
    var holdsTop = false
    var problem: String?
    @ViewBuilder var content: () -> Content
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .top, spacing: 0) { if back != nil || skip != nil || holdsTop { topBar } }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .background(Theme.background)
        .accessibilityAction(.escape) { back?() }
    }

    private var topBar: some View {
        HStack {
            if let back {
                Button(action: back) {
                    SVGIcon.chevronLeft.stroked(size: 24, lineWidth: 2.2)
                        .foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(backLabel)
                .accessibilityIdentifier("join.back")
            }
            Spacer()
            if let skip {
                Button(action: skip.action) {
                    Text(skip.title)
                        .font(.figtree(size: 16, .semibold, relativeTo: .callout))
                        .foregroundStyle(Theme.inkSoft)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier(skip.id)
            }
        }
        .buttonStyle(.pressable)
        .frame(minHeight: 44)
        .padding(.horizontal, 10)
        .background(Theme.background)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.accentLine)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("crews.error")
            }
            buttons()
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Theme.background)
        .onChange(of: problem) { _, new in
            if let new { AccessibilityNotification.Announcement(new).post() }
        }
    }
}

struct JoinSkip {
    var title: String
    var id: String
    var action: () -> Void
}

/// A joining screen's title.
struct JoinTitle: View {
    var text: String
    var size: CGFloat = 38

    var body: some View {
        Text(text)
            .titleFont(size: size, relativeTo: .largeTitle)
            .foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct JoinText: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.figtree(.body))
            .foregroundStyle(Theme.inkSoft)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The apricot button. While something is on its way it says so and can't be tapped again.
struct JoinButton: View {
    var title: String
    var id: String
    var isBusy = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            if isBusy {
                ProgressView().tint(Theme.onAccent).accessibilityLabel("One moment")
            } else {
                Text(title)
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(isBusy)
        .accessibilityIdentifier(id)
    }
}

/// The words under the apricot button.
struct QuietButtonLabel: View {
    var title: String

    var body: some View {
        Text(title)
            .font(.figtree(size: 16, .semibold, relativeTo: .callout))
            .foregroundStyle(Theme.ink)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
    }
}

/// A field with big title letters and a line under it. All of it takes the tap, not only the letters.
struct JoinField: View {
    var label: String
    var placeholder: String
    var size: CGFloat
    var id: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.figtree(.callout))
                .foregroundStyle(Theme.inkMute)
                .accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(SeatLook.placeholder))
                .titleFont(size: size, relativeTo: .largeTitle)
                .foregroundStyle(Theme.ink)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused(focus)
                .frame(minHeight: 52)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
            Rectangle()
                .fill(focus.wrappedValue ? SeatLook.mine : Theme.line)
                .frame(height: 2.5)
        }
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
    }
}
