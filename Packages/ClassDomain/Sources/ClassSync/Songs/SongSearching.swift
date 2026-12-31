import Foundation
import ClassDomain

/// Finding songs for a photo post. `AppleSongSearch` asks Apple's free iTunes Search API; `FakeSongSearch` makes
/// them up, for the example people, previews and tests; `RealSongSearch` is the app's: Apple's songs, and the made-up
/// ones where they already are.
public protocol SongSearching: Sendable {
    /// Songs for what was typed, best first; empty when there are none or nothing was typed. Throws
    /// `SongSearchError`, or `CancellationError` when the calling task was cancelled (typing went on): show
    /// nothing for that. Wait until typing pauses (about 0.35 s) before asking: only some 20 requests a minute
    /// are allowed.
    func search(_ text: String) async throws -> [Song]

    /// The same, when the best answer takes more than one request (the songs of an artist). `early` gets what the
    /// first one found, if anything: show that when the rest takes long. It isn't called when that is all there is.
    func search(_ text: String, early: @escaping @Sendable ([Song]) async -> Void) async throws -> FoundSongs

    /// One song by Apple's id as it is now; nil when this phone's region doesn't have it.
    func song(id: Int) async throws -> Song?

    /// What a player opens for a preview link: the link itself, or in the fake a made-up tone on this phone.
    /// Always go through this, so Apple is never asked for a made-up song.
    func audioURL(for preview: URL) async throws -> URL

    /// The picture behind `Song.artwork`, `.largeArtwork` or `PostSong.artwork`, for `UIImage(data:)`. Always load
    /// covers with this (not `AsyncImage`), so Apple is never asked for a made-up one. Any error: draw no cover.
    func coverData(for artwork: URL) async throws -> Data
}

/// What a search came to.
public struct FoundSongs: Sendable, Hashable {
    public var songs: [Song]
    /// Looking for the artist's songs ended early, so the same search again may find more.
    public var isCutShort: Bool

    public init(_ songs: [Song], isCutShort: Bool = false) {
        self.songs = songs
        self.isCutShort = isCutShort
    }
}

extension SongSearching {
    public func search(_ text: String, early: @escaping @Sendable ([Song]) async -> Void) async throws -> FoundSongs {
        FoundSongs(try await search(text))
    }

    /// What a player opens for the song on a post. Nil: only the label (no preview, or clips are turned off).
    public func audioURL(for song: PostSong) async throws -> URL? {
        guard let preview = song.previewToPlay else { return nil }
        return try await audioURL(for: preview)
    }

    /// The same after the stored preview wouldn't play: looks the song up again. Nil: no preview any more. Once
    /// per song is enough.
    public func freshAudioURL(for song: PostSong) async throws -> URL? {
        guard song.previewToPlay != nil, let preview = try await self.song(id: song.id)?.previewToPlay else { return nil }
        return try await audioURL(for: preview)
    }
}

public enum SongSearchError: Error, Sendable, Hashable {
    case offline
    /// Too many requests; `retryIn` seconds from now it works again.
    case tooManyRequests(retryIn: TimeInterval)
    /// Apple answered with something else than songs.
    case unavailable

    /// What the screen says, with `hint` under it and a "Try again" button (docs/design/songs.md, section 2).
    public var message: String {
        switch self {
        case .offline: return "You’re offline, so songs can’t be searched."
        case .tooManyRequests, .unavailable: return "Songs can’t be searched right now."
        }
    }

    public var hint: String { "You can post the photo without one." }
}
