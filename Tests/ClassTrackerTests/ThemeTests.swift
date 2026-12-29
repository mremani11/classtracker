import XCTest
import SwiftUI
import UIKit
@testable import ClassTracker

/// The Tendance look: every font loads, and every colour token is the hex from
/// `docs/design/README.md` (Colour) in light and in dark. The table below is copied from the
/// README on purpose, separately from `ThemeToken`, so a typo in either shows up here.
final class ThemeTests: XCTestCase {

    // MARK: Fonts

    /// Each PostScript name resolves, so `UIAppFonts` lists the files and they're in the bundle.
    func testEveryFontNameResolves() {
        XCTAssertEqual(AppFont.all.count, 7)
        for name in AppFont.all {
            XCTAssertNotNil(UIFont(name: name, size: 17), "Font \(name) didn't load")
        }
    }

    func testFigtreeWeightsUseShippedFonts() {
        for weight in [FigtreeWeight.regular, .medium, .semibold, .bold] {
            XCTAssertTrue(AppFont.all.contains(weight.fontName))
            XCTAssertNotNil(UIFont(name: weight.fontName, size: 15), weight.fontName)
        }
    }

    func testNoDesignSizeUnder13() {
        let styles: [Font.TextStyle] = [.largeTitle, .title, .title2, .title3, .headline, .body,
                                        .callout, .subheadline, .footnote, .caption, .caption2]
        for style in styles {
            XCTAssertGreaterThanOrEqual(AppFont.size(style), 13, "\(style)")
        }
    }

    // MARK: Colours

    /// (light, dark) from the README's Colour table, plus the text colour on gold.
    private let documented: [ThemeToken: (light: String, dark: String)] = [
        .accent: ("F2A27A", "F2A27A"),
        .onAccent: ("5A1D11", "5A1D11"),
        .accentLine: ("A8321F", "F2A27A"),
        .background: ("FBF4E8", "141110"),
        .card: ("F3E9D8", "1E1A17"),
        .bar: ("F1E6D3", "221D19"),
        .raised: ("E6D8C1", "2E2722"),
        .line: ("B7A386", "5A4E44"),
        .ink: ("2A1B14", "F2ECE4"),
        .inkSoft: ("4B382D", "D9CFC3"),
        .inkMute: ("6B5648", "B3A99D"),
        .inkFaint: ("86725F", "8F8070"),
        .missed: ("D8D9DD", "3C3D41"),
        .onMissed: ("55575E", "C3C4C9"),
        .gold: ("E3B567", "E3B567"),
        .onGold: ("2A1C04", "2A1C04"),
    ]

    func testEveryTokenIsDocumented() {
        XCTAssertEqual(Set(ThemeToken.allCases), Set(documented.keys))
    }

    func testTokensResolveToDocumentedHexInLightAndDark() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        for token in ThemeToken.allCases {
            guard let expected = documented[token] else {
                XCTFail("\(token) missing from the documented table")
                continue
            }
            XCTAssertEqual(Self.hex(token.uiColor.resolvedColor(with: light)), expected.light, "\(token) light")
            XCTAssertEqual(Self.hex(token.uiColor.resolvedColor(with: dark)), expected.dark, "\(token) dark")
        }
    }

    func testBadgeColours() {
        let expected: [BadgeTone: String] = [
            .perfectWeek: "E3B567", .earlyBird: "A9BAC2", .comeback: "F2A27A", .gettingBetter: "C5CDA6",
        ]
        for tone in BadgeTone.allCases {
            XCTAssertEqual(Self.hex(UIColor(hex: tone.fillHex)), expected[tone], "\(tone)")
        }
    }

    func testBetColours() {
        XCTAssertEqual(Self.hex(UIColor(hex: Theme.Bet.deskHex)), "5B3D2E")
        XCTAssertEqual(Self.hex(UIColor(hex: Theme.Bet.paperHex)), "F3EBDD")
        XCTAssertEqual(Self.hex(UIColor(hex: Theme.Bet.penHex)), "24324F")
    }

    /// A button that can't be used can still be read, in both looks.
    func testOffButtonsCanBeRead() {
        let pairs: [(String, Color, Color)] = [
            ("the main button", OffButton.text, OffButton.fill), ("on a card", InverseCard.soft, InverseCard.fill),
            ("on Were you there?", Theme.onAccent.opacity(0.85), Theme.accent),
        ]
        for look in [UIUserInterfaceStyle.light, .dark] {
            for (name, text, fill) in pairs {
                XCTAssertGreaterThanOrEqual(Self.contrast(text, on: fill, look), 4.5, "\(name), \(look == .dark ? "dark" : "light")")
            }
        }
    }

    /// WCAG contrast of `text` as it's drawn on `fill`.
    private static func contrast(_ text: Color, on fill: Color, _ look: UIUserInterfaceStyle) -> CGFloat {
        func rgba(_ color: Color) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: look)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b, a]
        }
        func light(_ c: [CGFloat]) -> CGFloat {
            let v = c.prefix(3).map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
        }
        let back = rgba(fill), front = rgba(text)
        let drawn = (0..<3).map { front[$0] * front[3] + back[$0] * (1 - front[3]) }
        let both = [light(drawn), light(back)].sorted()
        return (both[1] + 0.05) / (both[0] + 0.05)
    }

    /// "RRGGBB" of a colour's sRGB components.
    private static func hex(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return "not RGB" }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
