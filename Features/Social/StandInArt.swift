import SwiftUI
import UIKit
import ClassSync

/// Stand-ins for pictures that don't exist: the drawn classroom from the mockups for the made-up
/// photos of fake data mode, and one muted colour per person for people without a profile picture.
/// Never used for a real photo that couldn't be loaded, and never for a status.
enum StandInArt {
    /// The mockups' "photo" colours: BIO blue, CHEM orange, STAT green, HIST indigo, ECON brown,
    /// teal and plum.
    static let tones: [UInt32] = [0x3D6B8A, 0xB0633F, 0x5E7E48, 0x4B5190, 0x94592F, 0x35776B, 0x80567A]

    /// A few names keep the colour they have in the mockups, so fake data looks like the pictures.
    private static let drawnPeople: [String: UInt32] = [
        "jo": 0x3D6B8A, "priya": 0xB0633F, "oscar": 0x4B5190, "ria": 0x5E7E48, "dev": 0x35776B, "sam": 0x94592F,
        "riley": 0x35776B, "jordan": 0x4B5190, "casey": 0xB0633F, SeedData.meID: 0x80567A,
    ]
    private static let drawnClasses: [String: UInt32] = [
        "BIO": 0x3D6B8A, "CHEM": 0xB0633F, "STAT": 0x5E7E48, "ECON": 0x94592F, "HIST": 0x4B5190, "PHYS": 0x35776B,
    ]

    static func personTone(_ memberID: String) -> UInt32 {
        drawnPeople[memberID] ?? StableHash.pick(tones, for: memberID)
    }

    static func classTone(_ label: String) -> UInt32 {
        drawnClasses[String(label.prefix { $0.isLetter }).uppercased()] ?? StableHash.pick(tones, for: label)
    }

    /// Which part of the drawing a place shows (the mockups' SVG view boxes).
    enum Crop: String {
        case story, home, comments, tile, square

        var box: CGRect {
            switch self {
            case .story: return CGRect(x: 0, y: -90, width: 402, height: 780)
            case .home: return CGRect(x: 0, y: 0, width: 402, height: 452)
            case .comments: return CGRect(x: 0, y: -8, width: 402, height: 330)
            case .tile: return CGRect(x: 20, y: 60, width: 360, height: 400)
            case .square: return CGRect(x: 60, y: 80, width: 250, height: 420)
            }
        }
    }

    private static let cache = NSCache<NSString, UIImage>()

    private static let white = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
        UIColor.white.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
    }

    /// The classroom: a whiteboard with three lines and two rows of heads (`PickHome.html`).
    static func classroom(_ label: String, crop: Crop) -> UIImage {
        if FakePreview.whitePhotos { return white }
        let tone = classTone(label)
        let key = "\(tone)|\(crop.rawValue)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let box = crop.box
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: box.size, format: format).image { context in
            let cg = context.cgContext
            UIColor(hex: tone).setFill()
            cg.fill(CGRect(origin: .zero, size: box.size))
            cg.translateBy(x: -box.minX, y: -box.minY)

            func white(_ alpha: CGFloat) -> UIColor { UIColor.white.withAlphaComponent(alpha) }
            white(0.06).setFill()
            cg.fill(CGRect(x: -60, y: -300, width: 522, height: 560))
            white(0.34).setFill()
            UIBezierPath(roundedRect: CGRect(x: 52, y: 104, width: 236, height: 132), cornerRadius: 8).fill()
            white(0.5).setStroke()
            for (y, length) in [(136, 112), (160, 150), (184, 84)] as [(CGFloat, CGFloat)] {
                let line = UIBezierPath()
                line.move(to: CGPoint(x: 76, y: y))
                line.addLine(to: CGPoint(x: 76 + length, y: y))
                line.lineWidth = 7
                line.lineCapStyle = .round
                line.stroke()
            }
            func person(x: CGFloat, y: CGFloat, head: CGFloat, width: CGFloat, corner: CGFloat, neck: CGFloat) {
                UIBezierPath(ovalIn: CGRect(x: x - head, y: y - head, width: 2 * head, height: 2 * head)).fill()
                UIBezierPath(roundedRect: CGRect(x: x - width / 2, y: y + neck, width: width, height: 400),
                             cornerRadius: corner).fill()
            }
            let dark = UIColor(hex: 0x0A0C12)
            dark.withAlphaComponent(0.28).setFill()
            for (i, x) in ([20, 94, 168, 242, 316, 390] as [CGFloat]).enumerated() {
                person(x: x, y: i % 2 == 0 ? 292 : 298, head: 17, width: 56, corner: 24, neck: 25)
            }
            dark.withAlphaComponent(0.42).setFill()
            for (i, x) in ([-4, 100, 204, 308, 412] as [CGFloat]).enumerated() {
                person(x: x, y: i % 2 == 0 ? 372 : 378, head: 28, width: 92, corner: 39, neck: 36)
            }
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// The mockups' round stand-in for a person without a picture: head and shoulders in white on their
/// colour. Never initials.
struct PersonSilhouette: View {
    var memberID: String
    /// Filling a tall photo instead of a circle: smaller, and lower so names fit above the head.
    var isPortrait = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let s = min(w, h) * (isPortrait ? 0.8 : 1)
            let middle = h * (isPortrait ? 0.62 : 0.5)
            ZStack {
                Color(uiColor: UIColor(hex: StandInArt.personTone(memberID)))
                Circle()
                    .fill(.white.opacity(0.32))
                    .frame(width: s * 0.42, height: s * 0.42)
                    .position(x: w / 2, y: middle - s * 0.10)
                Ellipse()
                    .fill(.white.opacity(0.32))
                    .frame(width: s * 1.2, height: s * 0.92)
                    .position(x: w / 2, y: middle + s * 0.54)
            }
            .frame(width: w, height: h)
            .clipped()
        }
    }
}

/// A person's picture filling its frame (the Board's two halves, a Crew card without enough photos).
struct MemberPortrait: View {
    var memberID: String

    var body: some View {
        let data = SocialModel.shared.profilePicture(memberID)
        if let image = ProfilePictureCache.shared.image(for: memberID, data: data) {
            Color.clear
                .overlay { Image(uiImage: image).resizable().scaledToFill() }
                .clipped()
                .contentShape(Rectangle())
        } else {
            PersonSilhouette(memberID: memberID, isPortrait: true)
        }
    }
}
