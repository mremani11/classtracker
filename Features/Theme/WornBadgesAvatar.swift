import SwiftUI
import UIKit
import ClassDomain

/// A round profile picture wearing up to 3 badges (`docs/design/source/PickShelf.html`). The badges
/// stick out a little over the edge and scale with the picture; the frame is the picture's, so leave
/// about an eighth of `size` free around it. Meant for big pictures, 64 pt and up: below that the
/// badges are too small to read, use a plain `MemberAvatar`. How often one was earned isn't on it: at 64 pt
/// a badge is 23 pt and a number on it couldn't be read. The shelf and the badge rows say it.
///
///     WornBadgesAvatar(memberID: id, name: name, size: 96)
struct WornBadgesAvatar: View {
    var memberID: String
    var name: String
    var size: CGFloat
    /// The thin edge around each badge: the colour behind the picture.
    var edge: Color = Theme.background
    /// Nil: the ones they wear now.
    var badges: [BadgeKind]? = nil

    private struct Spot {
        var x: CGFloat
        var y: CGFloat
        var tilt: Double
    }

    /// Centre of each badge in the mockup's 150 pt picture, and its tilt, in wearing order.
    private static let spots = [Spot(x: 139, y: 119, tilt: 9), Spot(x: 9, y: 115, tilt: -10), Spot(x: 135, y: 19, tilt: 12)]

    var body: some View {
        let badges = self.badges ?? SocialModel.shared.wornBadges(memberID)
        let scale = size / 150
        picture
            .overlay {
                ZStack {
                    ForEach(Array(badges.prefix(Self.spots.count).enumerated()), id: \.element) { index, kind in
                        BadgeSquare(kind: kind, size: 54 * scale, border: edge, borderWidth: 4 * scale)
                            .rotationEffect(.degrees(Self.spots[index].tilt))
                            .position(x: Self.spots[index].x * scale, y: Self.spots[index].y * scale)
                            .transition(.opacity)
                    }
                }
                .frame(width: size, height: size)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(badges.isEmpty ? "Profile picture"
                                : "Profile picture with \(badges.map(BadgeWords.title).joined(separator: ", "))")
    }

    /// Mine from this phone: I have one without a Crew too.
    @ViewBuilder
    private var picture: some View {
        if memberID == CrewScreens.myID || memberID == AppDataModel.liveMember.id {
            MyAvatar(size: size)
        } else {
            MemberAvatar(memberID: memberID, name: name, size: size)
        }
    }
}

/// The badges someone wears, for a picture that fills its frame instead of a circle (the Board's halves):
/// under each other along its edge, clear of the face, tilted like on the round one.
struct WornBadgesColumn: View {
    var badges: [BadgeKind]
    var size: CGFloat = 28

    private static let tilts: [Double] = [-8, 6, -5]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(badges.prefix(Self.tilts.count).enumerated()), id: \.element) { index, kind in
                BadgeSquare(kind: kind, size: size, border: .white, borderWidth: size * 6 / 128)
                    .rotationEffect(.degrees(Self.tilts[index]))
            }
        }
        .accessibilityHidden(true)
    }
}
