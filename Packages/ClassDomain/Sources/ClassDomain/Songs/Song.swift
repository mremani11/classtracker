import Foundation

/// A song found in Apple's search. Picking one for a photo makes a `PostSong` of it.
public struct Song: Sendable, Hashable, Identifiable {
    /// Apple's track id.
    public let id: Int
    public let title: String
    public let artist: String
    /// Its page in Apple Music.
    public let link: URL
    /// The preview, when Apple has one. To play it use `previewToPlay`.
    public let previewLink: URL?
    /// The cover, for a row or the pill on a photo: 150 px, which is up to 50 pt on a 3x screen. Load covers with
    /// `SongSearching.coverData(for:)`.
    public let artwork: URL?
    /// The same cover for up to 150 pt: 450 px.
    public let largeArtwork: URL?
    /// Marked "Explicit" by Apple.
    public let isExplicit: Bool
    /// The clean version of a song that also has an explicit one.
    public let isClean: Bool

    /// Nil when it has no title, artist or Apple Music page. A preview or cover from anywhere but Apple is dropped.
    public init?(id: Int, title: String, artist: String, link: String, preview: String? = nil, artwork: String? = nil,
                 isExplicit: Bool = false, isClean: Bool = false) {
        let title = SongText.clean(title), artist = SongText.clean(artist)
        guard id > 0, !title.isEmpty, !artist.isEmpty, let page = AppleLinks.page(link) else { return nil }
        self.id = id
        self.title = title
        self.artist = artist
        self.link = page
        previewLink = AppleLinks.preview(preview)
        self.artwork = AppleLinks.artwork(artwork, pixels: Self.coverPixels)
        largeArtwork = AppleLinks.artwork(artwork, pixels: Self.largeCoverPixels)
        self.isExplicit = isExplicit
        self.isClean = isClean
    }

    public static let coverPixels = 150
    public static let largeCoverPixels = 450

    /// The preview, or nil: Apple has none, or clips are turned off (`SongPlayback`).
    public var previewToPlay: URL? { SongPlayback.toPlay(previewLink) }
}

/// The song on a photo post: which one, where its clip starts, and what is needed to show it and open it in Apple
/// Music. Never the audio. Chosen when posting and never changed. One that breaks a rule can't be made, so a post
/// with a song that makes no sense is a post without a song.
public struct PostSong: Sendable, Hashable, Identifiable {
    /// Apple's track id.
    public let id: Int
    public let title: String
    public let artist: String
    /// Its page in Apple Music.
    public let link: URL
    /// The preview as it was when posting; nil: Apple had none, so there is only the label. It can stop working:
    /// look the song up again by `id` then. To play it use `previewToPlay`.
    public let previewLink: URL?
    /// The small cover (`Song.artwork`). Nil: Apple had none, or what is stored isn't a link to Apple's covers.
    public let artwork: URL?
    /// Where the clip starts, in seconds: 0 to `SongClip.latestStart`.
    public let start: TimeInterval
    public let isExplicit: Bool

    /// The picked song, from `start` in a preview of `previewLength` seconds (as the player measured it).
    public init(_ song: Song, start: TimeInterval = 0, previewLength: TimeInterval = SongClip.maxPreviewLength) {
        id = song.id
        title = song.title
        artist = song.artist
        link = song.link
        previewLink = song.previewLink
        artwork = song.artwork
        self.start = song.previewLink == nil ? 0 : SongClip.start(start, previewLength: previewLength)
        isExplicit = song.isExplicit
    }

    /// From stored fields. Nil when anything in it breaks a rule, except the cover: a bad one is only left out.
    public init?(id: Int, title: String, artist: String, link: String, preview: String?, artwork: String? = nil,
                 start: TimeInterval, isExplicit: Bool) {
        let title = SongText.clean(title), artist = SongText.clean(artist)
        guard id > 0, !title.isEmpty, !artist.isEmpty, let page = AppleLinks.page(link),
              start.isFinite, (0...SongClip.latestStart).contains(start) else { return nil }
        let previewLink = AppleLinks.preview(preview)
        guard preview == nil || previewLink != nil else { return nil }
        self.id = id
        self.title = title
        self.artist = artist
        self.link = page
        self.previewLink = previewLink
        self.artwork = AppleLinks.artwork(artwork, pixels: Song.coverPixels)   // whatever size the post says
        self.start = start
        self.isExplicit = isExplicit
    }

    /// The preview, or nil: there is none, or clips are turned off (`SongPlayback`).
    public var previewToPlay: URL? { SongPlayback.toPlay(previewLink) }

    /// What plays of a preview of `previewLength` seconds.
    public func clip(previewLength: TimeInterval) -> ClosedRange<TimeInterval> {
        SongClip.range(start: start, previewLength: previewLength)
    }
}

/// Decoding goes through the same checks and throws when they fail; whoever holds one reads it with `try?`.
extension PostSong: Codable {
    enum CodingKeys: String, CodingKey { case id, title, artist, link, preview, artwork, start, isExplicit }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let song = PostSong(id: try c.decode(Int.self, forKey: .id),
                                  title: try c.decode(String.self, forKey: .title),
                                  artist: try c.decode(String.self, forKey: .artist),
                                  link: try c.decode(String.self, forKey: .link),
                                  preview: try c.decodeIfPresent(String.self, forKey: .preview),
                                  artwork: (try? c.decodeIfPresent(String.self, forKey: .artwork)) ?? nil,
                                  start: try c.decode(Double.self, forKey: .start),
                                  isExplicit: try c.decodeIfPresent(Bool.self, forKey: .isExplicit) ?? false) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a valid song"))
        }
        self = song
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(artist, forKey: .artist)
        try c.encode(link.absoluteString, forKey: .link)
        try c.encodeIfPresent(previewLink?.absoluteString, forKey: .preview)
        try c.encodeIfPresent(artwork?.absoluteString, forKey: .artwork)
        try c.encode(start, forKey: .start)
        try c.encode(isExplicit, forKey: .isExplicit)
    }
}

/// A title or an artist as it is shown and stored: one line, no control characters, not endless.
public enum SongText {
    public static let maxCharacters = 100
    /// What the Firestore rules allow. An emoji can be many bytes, so characters alone aren't enough.
    public static let maxBytes = 400

    public static func clean(_ raw: String) -> String {
        let oneLine = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var scalars = String.UnicodeScalarView()
        // Control characters, and the marks that turn the direction of the text around them.
        scalars.append(contentsOf: oneLine.unicodeScalars.filter {
            $0.properties.generalCategory != .control
                && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value)
        })
        let text = String(scalars).trimmingCharacters(in: .whitespaces)
        guard text.count > maxCharacters || text.utf8.count > maxBytes else { return text }
        var out = "", bytes = 0
        for c in text.prefix(maxCharacters - 1) {
            bytes += String(c).utf8.count
            guard bytes <= maxBytes - 3 else { break }   // "…" is 3 bytes
            out.append(c)
        }
        return out.isEmpty ? "" : out.trimmingCharacters(in: .whitespaces) + "…"
    }
}
