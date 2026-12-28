import SwiftUI
import ClassDomain

/// The top of an empty Home (`docs/design/screens/17-first-day-*.jpg`): one next step on brick, with a picture made
/// of the app's own shapes. The same in light and dark, like the photos that come in its place.
struct FirstStepCard: View {
    enum Art: Equatable {
        /// A week on Me, still to be filled.
        case week
        /// Me and the seats next to me.
        case seats
        case freeSeats
        /// Where the photo will be.
        case photo(String?)

        init(_ step: FirstStep) {
            switch step {
            case .join: self = .freeSeats
            case .addClasses: self = .week
            case .invite: self = .seats
            case .classIsOn(let label): self = .photo(ClassLabel.short(label))
            case .nextClass(let next): self = .photo(ClassLabel.short(next.classLabel))
            case .wait: self = .photo(nil)
            }
        }
    }

    var words: FirstStepWords
    var art: Art
    var act: () -> Void = {}

    @Environment(\.crewNamesBottom) private var namesBottom
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: max(108, namesBottom + 12))
            Spacer(minLength: 0)
            FirstStepArt(art: art)
                .scaleEffect(textSize.isAccessibilitySize ? 0.8 : 1)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            Spacer(minLength: 18)
            VStack(alignment: .leading, spacing: 6) {
                if !words.kicker.isEmpty {
                    Text(words.kicker).font(.figtree(.footnote)).foregroundStyle(PhotoText.soft)
                }
                BalancedText {
                    Text(words.title)
                        .titleFont(size: 29, relativeTo: .title)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(words.sub)
                    .font(.figtree(.footnote))
                    .foregroundStyle(PhotoText.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.empty")
            if let button = words.button {
                Button(button, action: act)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 16)
                    .accessibilityIdentifier("home.step")
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, minHeight: 452, alignment: .leading)
        .background(Theme.onAccent)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
    }
}

private struct FirstStepArt: View {
    var art: FirstStepCard.Art

    private static let line = Theme.accent.opacity(0.62)

    var body: some View {
        switch art {
        case .week: week
        case .seats:
            HStack(alignment: .bottom, spacing: 20) {
                Seat(bar: Theme.accent) { MyAvatar(size: $0) }.frame(width: 112)
                free(78)
                free(78)
            }
        case .freeSeats:
            HStack(spacing: 20) { ForEach(0..<3, id: \.self) { _ in free(84) } }
        case .photo(let label): photo(label)
        }
    }

    private func free(_ width: CGFloat) -> some View {
        Seat(bar: Theme.accent.opacity(0.2)) { _ in FreeDot(color: Self.line, lineWidth: 2.5, dash: [6, 5]) }.frame(width: width)
    }

    private var week: some View {
        let square = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                // Monday to Friday.
                ForEach(Array(Calendar.current.veryShortStandaloneWeekdaySymbols[1...5].enumerated()), id: \.offset) { _, day in
                    Text(day)
                        .font(.custom(AppFont.figtreeRegular, fixedSize: 13))
                        .foregroundStyle(PhotoText.soft)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(0..<5, id: \.self) { day in
                        if row == 0, day == 1 {
                            square.fill(Theme.accent)
                                .overlay { LogoMark().fill(Theme.onAccent).frame(width: 25, height: 33) }
                                .rotationEffect(.degrees(-5))
                        } else {
                            square.strokeBorder(Self.line, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        }
                    }
                }
                .frame(height: 70)
            }
        }
        .frame(width: 300)
    }

    private func photo(_ label: String?) -> some View {
        VStack(spacing: 12) {
            SVGIcon.camera.stroked(size: 44, lineWidth: 2)
            if let label {
                Text(label)
                    .font(.custom(AppFont.bricolageSemiBold, fixedSize: 19))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 14)
            }
        }
        .foregroundStyle(Theme.accent)
        .frame(width: 172, height: 206)
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Self.line, style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
        }
        .rotationEffect(.degrees(-3))
    }
}
