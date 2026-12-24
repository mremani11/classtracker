import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// The logo as a seat (docs/design/README.md, "Welcome, invite and join"): the bar is the chair, the dot is
/// whoever sits in it. A free seat has a dashed circle there. This is the only place the dot may be a
/// picture; it's always round and keeps the logo's curved gap.
struct Seat<Dot: View>: View {
    var bar: Color
    /// Gets the dot's side.
    @ViewBuilder var dot: (CGFloat) -> Dot

    var body: some View {
        GeometryReader { geo in
            let side = geo.size.width * LogoMark.dotSide
            ZStack(alignment: .topLeading) {
                LogoMark(part: .bar).fill(bar)
                dot(side)
                    .frame(width: side, height: side)
                    .offset(y: geo.size.height * LogoMark.dotTop)
            }
        }
        .aspectRatio(LogoMark.aspectRatio, contentMode: .fit)
    }
}

/// Colours of the seats that aren't tokens (`docs/design/source/PickSeat.html`, `PickSeatLight.html`).
enum SeatLook {
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }

    /// My seat and the big one: brick on cream, apricot on dark, as the logo rules say.
    static let mine = dynamic(light: 0x5A1D11, dark: 0xF2A27A)
    static let others = dynamic(light: 0xD79A78, dark: 0x8F5F48)
    static let free = dynamic(light: 0xE6D8C1, dark: 0x3A302A)
    static let freeRing = dynamic(light: 0xB7A386, dark: 0x4A3D35)
    /// "Lab Rats" in the empty field.
    static let placeholder = dynamic(light: 0x75614F, dark: 0x8F8070)
}

/// The dashed circle of a free seat.
struct FreeDot: View {
    var color: Color
    var lineWidth: CGFloat = 2
    var dash: [CGFloat] = [5, 5]

    var body: some View {
        Circle()
            .inset(by: lineWidth / 2)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, dash: dash))
    }
}

/// A person's picture, or a silhouette.
struct PersonDot: View {
    var picture: UIImage?
    var side: CGFloat

    var body: some View { Avatar(image: picture, size: side) }
}

/// The dot drops in from the top and lands with one small bounce, in about 0.7 s, with a light tap, or
/// the one for something that worked when I'm in. With Reduce Motion it's simply there.
private struct DropsIn: ViewModifier {
    /// A new value: it drops again. Nil: nothing to drop.
    var trigger: Int?
    var isIn: Bool

    private static let fall = 0.434, up = 0.112, down = 0.154

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drops = 0
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: CGFloat(0), trigger: drops) { view, y in
                view.offset(y: y)
            } keyframes: { _ in
                KeyframeTrack {
                    MoveKeyframe(-330)
                    LinearKeyframe(0, duration: Self.fall, timingCurve: .easeIn)
                    LinearKeyframe(-22, duration: Self.up, timingCurve: .easeOut)
                    LinearKeyframe(0, duration: Self.down, timingCurve: .easeIn)
                }
            }
            .opacity(isShown ? 1 : 0)   // not at its place for a moment before it drops
            .task(id: trigger) {
                isShown = true
                guard trigger != nil else { return }
                if !reduceMotion {
                    drops += 1
                    try? await Task.sleep(for: .seconds(Self.fall))
                    guard !Task.isCancelled else { return }
                }
                if isIn { Haptics.success() } else { Haptics.tap() }
            }
    }
}

extension View {
    /// `trigger`: change it to drop the view in (again); nil shows it without moving.
    /// `isIn`: it lands because I'm in a Crew now.
    func dropsIn(_ trigger: Int?, isIn: Bool = false) -> some View { modifier(DropsIn(trigger: trigger, isIn: isIn)) }
}

/// The big seat with my picture landing in it.
struct MySeat: View {
    var picture: UIImage?
    var drop: Int?
    var width: CGFloat
    /// On "You're in".
    var isIn = false

    var body: some View {
        Seat(bar: SeatLook.mine) { side in
            PersonDot(picture: picture, side: side).dropsIn(drop, isIn: isIn)
        }
        .frame(width: width)
        .accessibilityHidden(true)
    }
}

/// The first 20 seats of a Crew, filling as people join.
struct SeatGrid: View {
    var seats: [String]
    var members: [Member]
    var me: String?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 5)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 20) {
            ForEach(0..<Seats.shown, id: \.self) { i in seat(i) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("join.seats")
    }

    private var spoken: String {
        let names = seats.compactMap { id in id == me ? "you" : members.first { $0.id == id }?.displayName }
        guard !names.isEmpty else { return "Seats" }
        return (names.count == 1 ? "1 seat taken: " : "\(names.count) seats taken: ") + names.joined(separator: ", ")
    }

    @ViewBuilder
    private func seat(_ i: Int) -> some View {
        if i < seats.count {
            Seat(bar: seats[i] == me ? SeatLook.mine : SeatLook.others) { side in
                SeatedMember(member: members.first { $0.id == seats[i] }, isMe: seats[i] == me, side: side)
            }
            .transition(.opacity)
        } else {
            Seat(bar: SeatLook.free) { _ in FreeDot(color: SeatLook.freeRing) }
        }
    }
}

private struct SeatedMember: View {
    var member: Member?
    var isMe: Bool
    var side: CGFloat

    var body: some View {
        let data = isMe ? (ProfilePictureStore.shared.data ?? member?.profilePicture) : member?.profilePicture
        if let member, let picture = ProfilePictureCache.shared.image(for: member.id, data: data) {
            PersonDot(picture: picture, side: side)
        } else if let member {
            PersonSilhouette(memberID: member.id).clipShape(Circle())
        } else {
            PersonDot(picture: nil, side: side)
        }
    }
}

/// The seats on the welcome screen: made-up people, as drawn, with the logo among them.
struct WelcomeSeats: View {
    private enum Sitter { case person(UInt32), free, logo }

    private static let seats: [Sitter] = [
        .person(0x3D6B8A), .free, .person(0x94592F), .person(0x5E7E48),
        .person(0x35776B), .person(0x4B5190), .logo, .person(0x80567A),
        .person(0x5E7E48), .person(0x94592F), .free, .person(0x3D6B8A),
    ]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 22), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 34) {
            ForEach(Self.seats.indices, id: \.self) { i in seat(Self.seats[i]) }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func seat(_ sitter: Sitter) -> some View {
        switch sitter {
        case .person(let hex): Seat(bar: SeatLook.others) { StandInPerson(color: Color(uiColor: UIColor(hex: hex)), side: $0) }
        case .free: Seat(bar: SeatLook.free) { _ in FreeDot(color: SeatLook.freeRing) }
        case .logo: Seat(bar: SeatLook.mine) { _ in Circle().fill(SeatLook.mine) }
        }
    }
}

/// Head and shoulders on a colour, as on the drawing.
private struct StandInPerson: View {
    var color: Color
    var side: CGFloat

    var body: some View {
        ZStack {
            color
            Circle().fill(.white.opacity(0.42))
                .frame(width: side * 0.36, height: side * 0.36)
                .position(x: side / 2, y: side * 0.42)
            Ellipse().fill(.white.opacity(0.42))
                .frame(width: side * 0.72, height: side * 0.56)
                .position(x: side / 2, y: side)
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
    }
}
