import SwiftUI
import UIKit

/// Tendance colour tokens, light and dark, copied verbatim from `docs/design/README.md` (Colour).
///
/// Every token is a dynamic colour defined in code (no asset catalog to edit without Xcode), so
/// it follows the phone's light/dark setting. `ThemeTests` checks each one against the documented
/// hex in both modes.
enum ThemeToken: String, CaseIterable {
    /// Apricot. Buttons, "went" squares, badges for something new. Same in both modes.
    case accent
    /// Brick. Text and icons on apricot, always.
    case onAccent
    /// Thin lines, rings and small accent text (apricot is too pale on cream).
    case accentLine
    case background
    /// Cards, rows.
    case card
    /// Tab bar, sheets.
    case bar
    /// Active tab, chips, buttons on cards.
    case raised
    /// Outlines, upcoming classes.
    case line
    /// Main text.
    case ink
    /// Secondary text.
    case inkSoft
    /// Small labels.
    case inkMute
    /// Empty circles to tick and controls that can't be used. Not for text.
    case inkFaint
    /// A missed class. Grey, never red.
    case missed
    /// The ✕ and text on a missed class.
    case onMissed
    /// Field trips only, and the winner's ring.
    case gold
    /// Text on gold.
    case onGold

    /// (light, dark) as 0xRRGGBB.
    var hex: (light: UInt32, dark: UInt32) {
        switch self {
        case .accent: return (0xF2A27A, 0xF2A27A)
        case .onAccent: return (0x5A1D11, 0x5A1D11)
        case .accentLine: return (0xA8321F, 0xF2A27A)
        case .background: return (0xFBF4E8, 0x141110)
        case .card: return (0xF3E9D8, 0x1E1A17)
        case .bar: return (0xF1E6D3, 0x221D19)
        case .raised: return (0xE6D8C1, 0x2E2722)
        case .line: return (0xB7A386, 0x5A4E44)
        case .ink: return (0x2A1B14, 0xF2ECE4)
        case .inkSoft: return (0x4B382D, 0xD9CFC3)
        case .inkMute: return (0x6B5648, 0xB3A99D)
        case .inkFaint: return (0x86725F, 0x8F8070)
        case .missed: return (0xD8D9DD, 0x3C3D41)
        case .onMissed: return (0x55575E, 0xC3C4C9)
        case .gold: return (0xE3B567, 0xE3B567)
        case .onGold: return (0x2A1C04, 0x2A1C04)
        }
    }

    /// The dynamic UIKit colour (resolves per trait collection).
    var uiColor: UIColor {
        let (light, dark) = hex
        if light == dark { return UIColor(hex: light) }
        let lightColor = UIColor(hex: light)
        let darkColor = UIColor(hex: dark)
        return UIColor { traits in traits.userInterfaceStyle == .dark ? darkColor : lightColor }
    }

    var color: Color { Color(uiColor: uiColor) }
}

/// The tokens as SwiftUI colours: `Theme.ink`, `Theme.card`, ...
///
/// Rules from the design: apricot (`accent`) means "you showed up" or "do this now", never
/// decoration. The selected tab is neutral. Missed is grey, never red. Never colour alone.
enum Theme {
    static let accent = ThemeToken.accent.color
    static let onAccent = ThemeToken.onAccent.color
    static let accentLine = ThemeToken.accentLine.color
    static let background = ThemeToken.background.color
    static let card = ThemeToken.card.color
    static let bar = ThemeToken.bar.color
    static let raised = ThemeToken.raised.color
    static let line = ThemeToken.line.color
    static let ink = ThemeToken.ink.color
    static let inkSoft = ThemeToken.inkSoft.color
    static let inkMute = ThemeToken.inkMute.color
    static let inkFaint = ThemeToken.inkFaint.color
    static let missed = ThemeToken.missed.color
    static let onMissed = ThemeToken.onMissed.color
    static let gold = ThemeToken.gold.color
    static let onGold = ThemeToken.onGold.color

    /// Text over photos: white on a dark gradient (up to 80% black at the bottom), in both modes.
    static let photoScrim = LinearGradient(colors: [.black.opacity(0), .black.opacity(0.8)],
                                           startPoint: .top, endPoint: .bottom)

    /// The bet is a paper object: the same in light and dark.
    enum Bet {
        static let deskHex: UInt32 = 0x5B3D2E
        static let paperHex: UInt32 = 0xF3EBDD
        static let penHex: UInt32 = 0x24324F

        static let desk = Color(uiColor: UIColor(hex: deskHex))
        static let paper = Color(uiColor: UIColor(hex: paperHex))
        /// Handwriting ink.
        static let pen = Color(uiColor: UIColor(hex: penHex))
        /// Printed text on the paper (from `docs/design/source/PickBet.html`).
        static let paperInk = Color(uiColor: UIColor(hex: 0x2A211B))
        /// Small printed labels on the paper (from `PickBet.html`).
        static let paperMute = Color(uiColor: UIColor(hex: 0x5E5046))
    }
}

/// Badge colours (design README) with the dark icon colour that sits on each (from
/// `docs/design/source/PickMe.html`). Same in light and dark.
enum BadgeTone: CaseIterable {
    case perfectWeek, earlyBird, comeback, gettingBetter

    var fillHex: UInt32 {
        switch self {
        case .perfectWeek: return 0xE3B567
        case .earlyBird: return 0xA9BAC2
        case .comeback: return 0xF2A27A
        case .gettingBetter: return 0xC5CDA6
        }
    }

    var iconHex: UInt32 {
        switch self {
        case .perfectWeek: return 0x2A1C06
        case .earlyBird: return 0x14202A
        case .comeback: return 0x5A1D11
        case .gettingBetter: return 0x1C210F
        }
    }

    var fill: Color { Color(uiColor: UIColor(hex: fillHex)) }
    var icon: Color { Color(uiColor: UIColor(hex: iconHex)) }
}

extension UIColor {
    /// An opaque sRGB colour from 0xRRGGBB.
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}
