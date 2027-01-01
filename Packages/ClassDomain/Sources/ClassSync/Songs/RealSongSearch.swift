import Foundation
import ClassDomain

/// What the app uses: every search is Apple's, and only the songs of `FakeSongSearch.catalogue` (they are on the
/// example people's photos) get their tone and cover on this phone, so Apple is never asked for one of those.
///
/// They are told apart by their exact links, which only that list has. A shared post that copies one gets a tone or
/// two colours from this phone, and nothing it can choose.
public struct RealSongSearch: SongSearching {
    private let apple: any SongSearching
    private let madeUp = FakeSongSearch()

    public init(apple: any SongSearching) { self.apple = apple }

    public func search(_ text: String) async throws -> [Song] { try await apple.search(text) }

    public func search(_ text: String, early: @escaping @Sendable ([Song]) async -> Void) async throws -> FoundSongs {
        try await apple.search(text, early: early)
    }

    /// Nil for the number of a made-up song: Apple doesn't know it, and a post that only has the number must not
    /// get a made-up tone for its own.
    public func song(id: Int) async throws -> Song? {
        if FakeSongSearch.catalogue.contains(where: { $0.id == id }) { return nil }
        return try await apple.song(id: id)
    }

    public func audioURL(for preview: URL) async throws -> URL {
        let isMadeUp = FakeSongSearch.catalogue.contains { $0.previewLink == preview }
        if isMadeUp { return try await madeUp.audioURL(for: preview) }
        return try await apple.audioURL(for: preview)
    }

    public func coverData(for artwork: URL) async throws -> Data {
        let isMadeUp = FakeSongSearch.catalogue.contains { $0.artwork == artwork || $0.largeArtwork == artwork }
        if isMadeUp { return try await madeUp.coverData(for: artwork) }
        return try await apple.coverData(for: artwork)
    }
}
