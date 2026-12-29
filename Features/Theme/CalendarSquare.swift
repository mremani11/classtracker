import SwiftUI
import UIKit

/// What a calendar square shows (design README, "Calendar squares").
enum CalendarSquareState {
    /// Went, with a photo: the photo, class name at the bottom.
    case wentWithPhoto(UIImage?)
    /// Went, no photo: apricot, brick logo mark, class name.
    case wentNoPhoto
    /// A friend confirmed it: the friend's picture on `raised`, class name and ✓.
    case friendConfirmed(UIImage?)
    /// Missed: grey, ✕, class name. Never red.
    case missed
    /// Unsure: apricot outline, "?", class name.
    case unsure
    /// Upcoming: thin outline, class name.
    case upcoming
    /// Not on this week: faint, the name struck out, "Off".
    case notOnThisWeek
    /// Over, without a result (from before the timetable was added): plain, nothing to say about it.
    case noResult
    /// On a field trip: the trip photo; gold outline for today.
    case fieldTrip(photo: UIImage?, isToday: Bool)
}

/// One class on the Me calendar or a friend's page. Never colour alone: every state also has a
/// shape (photo, mark, ✕, ?, ✓ or an outline) and the class name. `minHeight` is a minimum, so
/// the square grows with the text size instead of clipping.
struct CalendarSquare: View {
    var state: CalendarSquareState
    var className: String
    var minHeight: CGFloat = 108

    static let cornerRadius: CGFloat = 20

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 8)
            symbol
            if !isOff { Spacer(minLength: 4) }
            SquareName(text: caption, lines: 3)
                .foregroundStyle(textColor)
                .padding(.bottom, 9)
                .background {
                    if isPhoto { PhotoScrim(edge: .bottom, fade: 30, atEdge: 0.6).padding(.top, -30) }
                }
            if isOff { Spacer(minLength: 0) }
        }
        // As high as the highest one in its row.
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity)
        .background { fill }
        .clipShape(shape)
        .contentShape(Rectangle())   // a wide photo sticks out: it would catch the neighbours' taps
        .overlay { outline }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(className), \(accessibilityState)")
    }

    private var isOff: Bool {
        if case .notOnThisWeek = state { return true }
        return false
    }

    private var isPhoto: Bool {
        switch state {
        case .wentWithPhoto, .fieldTrip: return true
        default: return false
        }
    }

    private var caption: String {
        switch state {
        case .friendConfirmed: return "\(className) ✓"
        case .notOnThisWeek: return "Off"
        default: return className
        }
    }

    @ViewBuilder
    private var symbol: some View {
        switch state {
        case .wentNoPhoto:
            LogoMark()
                .fill(Theme.onAccent)
                .frame(width: 29, height: 38)
        case .friendConfirmed(let picture):
            Avatar(image: picture, size: 40)
        case .missed:
            Text("✕").titleFont(size: 24, relativeTo: .title2).foregroundStyle(Theme.onMissed)
        case .unsure:
            Text("?").titleFont(size: 24, relativeTo: .title2).foregroundStyle(Theme.accentLine)
        case .notOnThisWeek:
            // As drawn (04-class-not-on-done): the name struck out, then "Off".
            SquareName(text: className, lines: 2, isStruckOut: true)
                .foregroundStyle(Theme.inkMute)
        case .wentWithPhoto, .upcoming, .noResult, .fieldTrip:
            EmptyView()
        }
    }

    @ViewBuilder
    private var fill: some View {
        switch state {
        case .wentWithPhoto(let photo):
            PhotoFill(image: photo, standIn: Theme.raised)
        case .fieldTrip(let photo, _):
            PhotoFill(image: photo, standIn: Theme.gold.opacity(0.35))
        case .wentNoPhoto:
            Theme.accent
        case .friendConfirmed:
            Theme.raised
        case .missed:
            Theme.missed
        case .noResult:
            Theme.card
        case .unsure, .upcoming, .notOnThisWeek:
            Color.clear
        }
    }

    @ViewBuilder
    private var outline: some View {
        switch state {
        case .unsure:
            shape.strokeBorder(Theme.accentLine, lineWidth: 2)
        case .upcoming, .notOnThisWeek:
            shape.strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
        case .fieldTrip(_, let isToday):
            if isToday { shape.strokeBorder(Theme.gold, lineWidth: 2) }
        default:
            EmptyView()
        }
    }

    private var textColor: Color {
        switch state {
        case .wentWithPhoto, .fieldTrip: return .white
        case .wentNoPhoto: return Theme.onAccent
        case .missed: return Theme.onMissed
        case .upcoming, .notOnThisWeek, .noResult: return Theme.inkMute
        case .friendConfirmed, .unsure: return Theme.ink
        }
    }

    private var accessibilityState: String {
        switch state {
        case .wentWithPhoto: return "went, with a photo"
        case .wentNoPhoto: return "went"
        case .friendConfirmed: return "a friend confirmed it"
        case .missed: return "missed"
        case .unsure: return "unsure"
        case .upcoming: return "coming up"
        case .notOnThisWeek: return "not on this week"
        case .noResult: return "not counted"
        case .fieldTrip(_, let isToday): return isToday ? "field trip, today" : "field trip"
        }
    }
}

/// The class name on a square, with 8 pt to the border on each side. A long word gets a little less room and then
/// smaller letters, so that it's never broken in two ("Chemistr-y").
struct SquareName: View {
    var text: String
    var lines: Int
    var isStruckOut = false

    var body: some View {
        // The first one whose longest word fits.
        ViewThatFits(in: .horizontal) {
            name(13, inset: 8)
            name(13, inset: 5)
            name(12, inset: 5)
            name(11, inset: 5)
            // Seven days next to each other: not more lines than words, so a word shrinks and is never broken.
            words(10.5, lines: min(lines, max(1, text.split(separator: " ").count))).padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity)
    }

    private func words(_ size: CGFloat, lines: Int) -> some View {
        Text(text)
            .strikethrough(isStruckOut)
            .font(.figtree(size: size, .semibold, relativeTo: .caption))
            .multilineTextAlignment(.center)
            .lineLimit(lines)
            .minimumScaleFactor(0.75)
    }

    /// As wide as its longest word wants to be, for `ViewThatFits`; drawn in all the width there is.
    private func name(_ size: CGFloat, inset: CGFloat) -> some View {
        ZStack {
            VStack(spacing: 0) {
                ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) {
                    Text(String($0.element)).font(.figtree(size: size, .semibold, relativeTo: .caption)).fixedSize()
                }
            }
            .frame(height: 0)
            .hidden()
            words(size, lines: lines).frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
        }
        .padding(.horizontal, inset)
    }
}

/// A photo filling a square; the film for the text is behind the text.
private struct PhotoFill: View {
    var image: UIImage?
    var standIn: Color

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                standIn
            }
        }
    }
}
