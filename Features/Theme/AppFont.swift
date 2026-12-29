import SwiftUI
import UIKit

/// The four Tendance faces (design README, Type). The files live in `Features/Theme/Fonts`, are
/// listed under `UIAppFonts` in `project.yml`, and are static TTFs, so each weight has its own
/// PostScript name. Every name below was read from the font's `name` table (ID 6), not guessed;
/// `ThemeTests` checks that each one loads.
enum AppFont {
    /// Bricolage Grotesque 600: titles, captions on photos, numbers. Tracking −0.02 em.
    static let bricolageSemiBold = "BricolageGrotesque-SemiBold"
    /// Figtree 400–700: everything else.
    static let figtreeRegular = "Figtree-Regular"
    static let figtreeMedium = "Figtree-Medium"
    static let figtreeSemiBold = "Figtree-SemiBold"
    static let figtreeBold = "Figtree-Bold"
    /// Handwriting: the bet, yearbook notes, polaroid captions.
    static let reenieBeanie = "ReenieBeanie"
    /// Yearbook and weekly page titles only.
    static let alfaSlabOne = "AlfaSlabOne-Regular"

    static let all = [bricolageSemiBold, figtreeRegular, figtreeMedium, figtreeSemiBold, figtreeBold,
                      reenieBeanie, alfaSlabOne]

    /// Bricolage's −0.02 em tracking, in points, for a size.
    static func titleTracking(_ size: CGFloat) -> CGFloat { -0.02 * size }

    /// Bricolage's −0.02 em tracking for a text style's design size.
    static func titleTracking(_ style: Font.TextStyle) -> CGFloat { titleTracking(size(style)) }

    /// The design's sizes for each text style (README: nothing under 13). They scale with the
    /// user's text size because every font is made with `relativeTo:` that style.
    static func size(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 38
        case .title: return 28
        case .title2: return 24
        case .title3: return 20
        case .headline: return 17
        case .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 14
        case .caption: return 13
        case .caption2: return 13
        @unknown default: return 17
        }
    }
}

/// Figtree weights we ship.
enum FigtreeWeight {
    case regular, medium, semibold, bold

    var fontName: String {
        switch self {
        case .regular: return AppFont.figtreeRegular
        case .medium: return AppFont.figtreeMedium
        case .semibold: return AppFont.figtreeSemiBold
        case .bold: return AppFont.figtreeBold
        }
    }
}

extension Font {
    /// Figtree at the design size for `style`, scaling with that style. Headline defaults to
    /// semibold, the rest to regular.
    static func figtree(_ style: Font.TextStyle, _ weight: FigtreeWeight? = nil) -> Font {
        let w = weight ?? (style == .headline ? .semibold : .regular)
        return .custom(w.fontName, size: AppFont.size(style), relativeTo: style)
    }

    /// Figtree at an exact size, scaling like `relativeTo`.
    static func figtree(size: CGFloat, _ weight: FigtreeWeight = .regular,
                        relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight.fontName, size: size, relativeTo: style)
    }

    /// Bricolage Grotesque 600 at the design size for `style`. Pair with `.titleTracking(...)`.
    static func bricolage(_ style: Font.TextStyle) -> Font {
        .custom(AppFont.bricolageSemiBold, size: AppFont.size(style), relativeTo: style)
    }

    /// Bricolage Grotesque 600 at an exact size (big numbers 52–84, screen titles 38).
    static func bricolage(size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom(AppFont.bricolageSemiBold, size: size, relativeTo: style)
    }

    /// Reenie Beanie handwriting.
    static func handwriting(size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom(AppFont.reenieBeanie, size: size, relativeTo: style)
    }

    /// Alfa Slab One: yearbook and weekly page titles only.
    static func slab(size: CGFloat, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom(AppFont.alfaSlabOne, size: size, relativeTo: style)
    }
}

extension View {
    /// Bricolage title text: the face plus its −0.02 em tracking.
    func titleFont(_ style: Font.TextStyle) -> some View {
        font(.bricolage(style)).tracking(AppFont.titleTracking(AppFont.size(style)))
    }

    /// Bricolage at an exact size plus its −0.02 em tracking.
    func titleFont(size: CGFloat, relativeTo style: Font.TextStyle = .title) -> some View {
        font(.bricolage(size: size, relativeTo: style)).tracking(AppFont.titleTracking(size))
    }
}

/// What SwiftUI doesn't style: navigation titles in Bricolage, ink on the background, and the buttons of alerts.
/// Called once from `AppDelegate` at launch, before the first window.
@MainActor
enum ThemeAppearance {
    static func apply() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = ThemeToken.background.uiColor
        appearance.shadowColor = .clear
        let ink = ThemeToken.ink.uiColor
        // Screen title 38 (README, Type), scaled with the user's text size.
        if let large = UIFont(name: AppFont.bricolageSemiBold, size: 38) {
            appearance.largeTitleTextAttributes = [
                .font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large),
                .foregroundColor: ink,
                .kern: AppFont.titleTracking(38),
            ]
        }
        if let inline = UIFont(name: AppFont.bricolageSemiBold, size: 18) {
            appearance.titleTextAttributes = [
                .font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline),
                .foregroundColor: ink,
                .kern: AppFont.titleTracking(18),
            ]
        }
        let bar = UINavigationBar.appearance()
        bar.standardAppearance = appearance
        bar.compactAppearance = appearance
        // At the top of a list the bar itself must stay clear: since iOS 26 the large title belongs to the
        // scrolling content, so an opaque bar is painted over it and the title looks blank. The page behind
        // has the same background.
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        edge.largeTitleTextAttributes = appearance.largeTitleTextAttributes
        edge.titleTextAttributes = appearance.titleTextAttributes
        bar.scrollEdgeAppearance = edge
        // The questions of iOS: "Cancel" and "Stay" in ink. In `accentLine` they looked like the red of "Delete".
        UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = ink
    }
}
