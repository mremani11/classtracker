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
    /// Between the name and the border on each side: one that only just fits doesn't touch it.
    static let textInset: CGFloat = 8

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 8)
            symbol
            if !isOff { Spacer(minLength: 4) }
            Text(caption)
                .font(.figtree(size: 13, .semibold, relativeTo: .caption))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .foregroundStyle(textColor)
                .padding(.horizontal, Self.textInset)
                .padding(.bottom, 9)
                .frame(maxWidth: .infinity)
                .background {
                    if isPhoto { PhotoScrim(edge: .bottom, fade: 30, atEdge: 0.6).padding(.top, -30) }
                }
            if isOff { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, minHeight: minHeight)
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
            Text(className)
                .strikethrough()
                .font(.figtree(size: 13, .semibold, relativeTo: .caption))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .foregroundStyle(Theme.inkMute)
                .padding(.horizontal, Self.textInset)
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
