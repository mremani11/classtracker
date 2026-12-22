import Foundation

/// White text on a photo: how much black goes between them so it can be read on any photo (4.5:1, also
/// on a pure white one).
public enum PhotoContrast {
    /// The black behind text on a photo.
    public static let scrim = 0.58
    /// The opacity of secondary text on it; titles are plain white.
    public static let softText = 0.9

    /// WCAG contrast of white text at `textOpacity` on a grey photo of brightness `photo` (0…1, sRGB)
    /// under black at `scrim`.
    public static func ratio(textOpacity: Double, scrim: Double, photo: Double = 1) -> Double {
        let ground = photo * (1 - scrim)
        let text = textOpacity + (1 - textOpacity) * ground
        return (luminance(text) + 0.05) / (luminance(ground) + 0.05)
    }

    private static func luminance(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
}

/// How long to wait before asking for a photo again that couldn't be loaded.
public enum RetryDelay {
    /// `attempt`: how many tries failed before this wait, from 0. 2 s, doubling, at most a minute.
    public static func seconds(after attempt: Int) -> Double { min(60, 2 * pow(2, Double(min(max(0, attempt), 10)))) }
}
