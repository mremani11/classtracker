import Foundation

/// The only links a song may carry. They come from other people's posts, so a changed post must never make a
/// phone contact another server: https, one of Apple's hosts, nothing before the host (`user@`) and no port.
/// `firebase/firestore.rules` (`validSong`) checks the same; what passes here passes there.
public enum AppleLinks {
    /// Longest link taken, in characters (all ASCII). Search results have about 200.
    public static let maxLength = 1000

    /// The song's page in Apple Music.
    public static func page(_ text: String?) -> URL? {
        link(text) { $0 == "music.apple.com" || $0 == "itunes.apple.com" }
    }

    /// The 30-second preview: `audio-ssl.itunes.apple.com`, or another `audio…` host beside it.
    public static func preview(_ text: String?) -> URL? {
        link(text) { host in
            let end = ".itunes.apple.com"
            guard host.hasPrefix("audio"), host.hasSuffix(end) else { return false }
            return !host.dropLast(end.count).contains(".")
        }
    }

    /// Cover art: `is1-ssl.mzstatic.com`, or another host beside it.
    ///
    /// The end of the address says how large a picture Apple makes ("…/100x100bb.jpg"). One without a size there
    /// is refused, and so is a query, which could hide the real size: otherwise a changed post could make phones
    /// load a huge picture.
    ///
    /// `pixels`: the size wanted instead of the one in the address.
    public static func artwork(_ text: String?, pixels: Int? = nil) -> URL? {
        let end = ".mzstatic.com"
        guard let text, let url = link(text, { host in
            host.hasSuffix(end) && host.count > end.count && !host.dropLast(end.count).contains(".")
        }) else { return nil }
        guard !text.contains("?"), !text.contains("#"),
              let size = text.range(of: "/[0-9]+x[0-9]+bb[.][a-z]+$", options: .regularExpression),
              let dot = text[size].lastIndex(of: ".") else { return nil }
        guard let pixels else { return url }
        return artwork("\(text[..<size.lowerBound])/\(pixels)x\(pixels)bb\(text[dot...])")
    }

    private static let hostCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789-.")
    private static let pathCharacters =
        Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#@!$&'()*+,;=%")

    /// Reads the host itself instead of trusting a URL parser: everything between "https://" and the next "/".
    private static func link(_ text: String?, _ isApples: (String) -> Bool) -> URL? {
        let scheme = "https://"
        guard let text, text.utf8.count <= maxLength, text.hasPrefix(scheme) else { return nil }
        let rest = text.dropFirst(scheme.count)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let host = String(rest[..<slash]), path = rest[slash...]
        guard host.allSatisfy(hostCharacters.contains), isApples(host),
              path.count > 1, path.allSatisfy(pathCharacters.contains),
              let url = URL(string: text), url.absoluteString == text, url.host == host else { return nil }
        return url
    }
}
