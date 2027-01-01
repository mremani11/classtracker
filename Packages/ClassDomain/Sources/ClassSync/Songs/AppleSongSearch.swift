import Foundation
import ClassDomain

/// `SongSearching` on Apple's iTunes Search API: no key, no account. What is sent is the search text (or a part of
/// it, or a song's or an artist's id) and the phone's region, nothing else; the app's `fetch` adds no cookies.
public actor AppleSongSearch: SongSearching {
    /// Gets a URL, at most so many bytes: it stops loading and throws `SongSearchError.unavailable` when there are
    /// more. Throws `CancellationError` when it was cancelled, anything else when there is no answer at all.
    public typealias Fetch = @Sendable (_ url: URL, _ maxBytes: Int) async throws -> (data: Data, status: Int)

    public static let maxResults = 25
    static let defaultRegion = "US"
    static let keepsAnswersFor: TimeInterval = 600
    static let maxKeptAnswers = 30

    private let region: @Sendable () -> String?
    private let now: @Sendable () -> Date
    private let fetch: Fetch
    private var budget = RequestBudget()
    /// Recent answers, so typing back and forth asks once.
    private var kept: [URL: (at: Date, answer: Answer)] = [:]
    /// The most Apple gives of one artist, about 300 KB.
    static let maxArtistSongs = 200
    static let maxArtists = 10
    /// Requests one search may need on top of the first, to find the songs of an artist. When the first found
    /// nothing it goes on to the end, at most 9: three names, each with an artist and two lists of songs.
    static let maxExtraRequests = 5
    /// Left alone by those, so that searching itself goes on. Not when the first request found nothing.
    static let keptForSearches = 9
    /// No further request after so many seconds.
    static let maxLookupTime: TimeInterval = 6
    /// The longest answer taken. 25 songs are about 50 KB, a large cover at most about 200 KB.
    static let maxAnswerBytes = 1_000_000
    static let maxKeptCoverBytes = 5_000_000
    /// Covers already loaded, while the app runs: at most `maxKeptCoverBytes` together, the oldest goes first.
    private var covers: [(link: URL, data: Data)] = []
    /// Regions Apple has no store for.
    private var refusedRegions: Set<String> = []

    /// - Parameters:
    ///   - region: the phone's region, like "CA".
    ///   - fetch: gets a URL, see `Fetch`.
    public init(region: @escaping @Sendable () -> String?, now: @escaping @Sendable () -> Date = { Date() },
                fetch: @escaping Fetch) {
        self.region = region
        self.now = now
        self.fetch = fetch
    }

    public func search(_ text: String) async throws -> [Song] { try await search(text) { _ in }.songs }

    public func search(_ text: String, early: @escaping @Sendable ([Song]) async -> Void) async throws -> FoundSongs {
        let term = Self.term(text)
        guard !term.isEmpty else { return FoundSongs([]) }
        let found = try await ask("search", Self.query(term, "song", Self.maxResults)).songs
        let need = ArtistSongs.need(found, typed: term), ordinary = SongOrder.copiesLast(found, typed: term)
        guard need != .nothing else { return FoundSongs(ordinary) }
        if !ordinary.isEmpty { await early(ordinary) }
        let all = try await addingArtist(to: found, need, typed: term)
        return FoundSongs(SongOrder.copiesLast(all.songs, typed: term), isCutShort: all.isCutShort)
    }

    /// Looking further, for one search.
    private struct Lookup {
        /// Nothing was found yet, so it may ask more: "no songs" must be true.
        var isAll: Bool
        var since: Date
        var asked = 0
        /// Why it was cut short. From then on only kept answers are used.
        var failure: SongSearchError?
    }

    /// Nil: no answer, see `failure`. Throws only `CancellationError`.
    private func further(_ path: String, _ query: [(String, String)], _ lookup: inout Lookup) async throws -> Answer? {
        if let old = keptAnswer(path, query) { return old }
        guard lookup.failure == nil else { return nil }
        guard lookup.isAll || lookup.asked < Self.maxExtraRequests,
              abs(now().timeIntervalSince(lookup.since)) < Self.maxLookupTime else {
            lookup.failure = .unavailable
            return nil
        }
        lookup.asked += 1
        do {
            return try await ask(path, query, leaving: lookup.isAll ? 0 : Self.keptForSearches)
        } catch let error as SongSearchError {
            lookup.failure = error
            return nil
        }
    }

    /// With the songs of the artist that was typed. One request after the other, so typing on stops them. When one
    /// fails, what was found stays; when that is nothing, the failure is thrown, since there may well be songs.
    private func addingArtist(to found: [SongOrder.Found], _ need: ArtistSongs.Need,
                              typed: String) async throws -> (songs: [SongOrder.Found], isCutShort: Bool) {
        var looked: Set<Int> = [], others: [SongOrder.Found] = [], lookup = Lookup(isAll: found.isEmpty, since: now())
        let known = ArtistSongs.artist(in: found, typed: typed)
        var names = Array(ArtistSongs.names(in: typed).prefix(need == .artist ? 3 : 1))
        if known == nil {
            // First the ones already asked: after "che", typing on to "che og ginobili" needs one request, not four.
            let asked = Set(names.filter { keptAnswer("search", Self.artistQuery($0)) != nil })
            names = names.filter { asked.contains($0) } + names.filter { !asked.contains($0) }
        }
        for name in names {
            var candidate = name == typed ? known : nil
            if candidate == nil {
                let answer = try await further("search", Self.artistQuery(name), &lookup)
                candidate = ArtistSongs.artist(in: answer?.artists ?? [], typed: typed)
            }
            guard let match = candidate, need == .artist || match.isExact, looked.insert(match.artist.id).inserted else { continue }
            let query = [("id", "\(match.artist.id)"), ("entity", "song"), ("limit", "\(Self.maxArtistSongs)")]
            guard let songs = try await further("lookup", query, &lookup)?.songs, !songs.isEmpty else { continue }
            if match.rest.isEmpty { return (ArtistSongs.list(songs, by: match.artist, with: found, typed: typed), false) }
            // The whole text or the search itself led to this artist, so without the title theirs are still of use.
            if name == typed, match.isExact { others = ArtistSongs.tidied(songs, by: match.artist) }
            var titled = ArtistSongs.titled(match.rest, in: songs, by: match.artist)
            if titled.isEmpty, songs.count >= Self.maxArtistSongs * 9 / 10 {   // there are more: the newest
                let newest = try await further("lookup", query + [("sort", "recent")], &lookup)?.songs ?? []
                titled = ArtistSongs.titled(match.rest, in: newest, by: match.artist)
            }
            if !titled.isEmpty { return (ArtistSongs.list(titled: titled, with: found, typed: typed, need: need), false) }
        }
        let all = ArtistSongs.joined([found, others])
        if all.isEmpty, let failure = lookup.failure { throw failure }
        return (all, lookup.failure != nil)
    }

    public func song(id: Int) async throws -> Song? {
        guard id > 0 else { return nil }
        return try await load("lookup", [("id", "\(id)"), ("entity", "song")]).songs.first { $0.song.id == id }?.song
    }

    public func audioURL(for preview: URL) async throws -> URL {
        guard let link = AppleLinks.preview(preview.absoluteString) else { throw SongSearchError.unavailable }
        return link
    }

    /// Doesn't count as a search: covers come from other servers of Apple's, which have no such limit.
    public func coverData(for artwork: URL) async throws -> Data {
        // Only the sizes the app uses: a huge picture can be a small file.
        guard let link = [Song.coverPixels, Song.largeCoverPixels].lazy
            .compactMap({ AppleLinks.artwork(artwork.absoluteString, pixels: $0) })
            .first(where: { $0 == artwork }) else { throw SongSearchError.unavailable }
        if let cover = covers.first(where: { $0.link == link }) { return cover.data }
        let answer = try await get(link)
        guard answer.status == 200, !answer.data.isEmpty else { throw SongSearchError.unavailable }
        if !covers.contains(where: { $0.link == link }) { covers.append((link, answer.data)) }
        while covers.reduce(0, { $0 + $1.data.count }) > Self.maxKeptCoverBytes { covers.removeFirst() }
        return answer.data
    }

    // MARK: Asking

    private func get(_ url: URL) async throws -> (data: Data, status: Int) {
        do {
            let answer = try await fetch(url, Self.maxAnswerBytes)
            guard answer.data.count <= Self.maxAnswerBytes else { throw SongSearchError.unavailable }
            return answer
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw (error as? SongSearchError) ?? SongSearchError.offline
        }
    }

    private var country: String {
        guard let code = region()?.uppercased(), code.count == 2, code.allSatisfy({ $0.isASCII && $0.isLetter }),
              !refusedRegions.contains(code) else { return Self.defaultRegion }
        return code
    }

    private static func query(_ term: String, _ entity: String, _ limit: Int) -> [(String, String)] {
        [("term", term), ("media", "music"), ("entity", entity), ("limit", "\(limit)")]
    }

    private static func artistQuery(_ name: String) -> [(String, String)] { query(name, "musicArtist", maxArtists) }

    private func key(_ path: String, _ query: [(String, String)]) -> URL? {
        Self.url(path, query.map { ($0.0, $0.1.lowercased()) } + [("country", country)])
    }

    private func keptAnswer(_ path: String, _ query: [(String, String)]) -> Answer? {
        guard let link = key(path, query), let old = kept[link],
              abs(now().timeIntervalSince(old.at)) < Self.keepsAnswersFor else { return nil }
        return old.answer
    }

    /// A kept answer, or a new one.
    private func ask(_ path: String, _ query: [(String, String)], leaving reserve: Int = 0) async throws -> Answer {
        if let old = keptAnswer(path, query) { return old }
        let answer = try await load(path, query, leaving: reserve)
        if kept.count >= Self.maxKeptAnswers, let oldest = kept.min(by: { $0.value.at < $1.value.at })?.key {
            kept[oldest] = nil
        }
        if let link = key(path, query) { kept[link] = (now(), answer) }   // the region can be another by now
        return answer
    }

    private func load(_ path: String, _ query: [(String, String)], leaving reserve: Int = 0) async throws -> Answer {
        let country = self.country
        guard let url = Self.url(path, query + [("country", country)]) else { throw SongSearchError.unavailable }
        if let wait = budget.take(at: now(), leaving: reserve) { throw SongSearchError.tooManyRequests(retryIn: wait) }
        let answer = try await get(url)
        switch answer.status {
        case 200:
            guard let read = Self.read(answer.data) else { throw SongSearchError.unavailable }
            return read
        case 400 where country != Self.defaultRegion:   // no store there
            refusedRegions.insert(country)
            return try await load(path, query, leaving: reserve)
        case 403, 429:   // how Apple says "too many"
            throw SongSearchError.tooManyRequests(retryIn: budget.refused(at: now()))
        default:
            throw SongSearchError.unavailable
        }
    }

    /// What is sent of what was typed: one line, at most 100 characters.
    static func term(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(100))
    }

    static func url(_ path: String, _ query: [(String, String)]) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "itunes.apple.com"
        parts.path = "/" + path
        parts.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        // A plus would be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    // MARK: Reading the answer

    /// Nil when it isn't an answer at all. Anything in it that isn't a whole song is skipped.
    private static func read(_ data: Data) -> Answer? {
        guard let rows = (try? JSONDecoder().decode(Rows.self, from: data))?.results else { return nil }
        return Answer(songs: rows.compactMap(\.found), artists: rows.compactMap(\.artist))
    }

    private struct Answer {
        var songs: [SongOrder.Found]
        var artists: [ArtistSongs.Artist]
    }

    private struct Rows: Decodable { var results: [Row] }

    private struct Row: Decodable {
        var found: SongOrder.Found?
        var artist: ArtistSongs.Artist?

        private struct ArtistFields: Decodable {
            var wrapperType: String
            var artistId: Int
            var artistName: String
        }

        private struct Fields: Decodable {
            var kind: String?
            var artistId: Int?
            var trackId: Int
            var trackName: String
            var artistName: String
            var trackViewUrl: String
            var previewUrl: String?
            var artworkUrl100: String?
            var trackExplicitness: String?
            var collectionName: String?
            var primaryGenreName: String?
        }

        init(from decoder: Decoder) throws {
            if let f = try? ArtistFields(from: decoder), f.wrapperType == "artist" {
                artist = ArtistSongs.Artist(id: f.artistId, name: f.artistName)
            }
            guard let f = try? Fields(from: decoder), f.kind == "song" else { return }
            let song = Song(id: f.trackId, title: f.trackName, artist: f.artistName, link: f.trackViewUrl,
                            preview: f.previewUrl, artwork: f.artworkUrl100,
                            isExplicit: f.trackExplicitness == "explicit", isClean: f.trackExplicitness == "cleaned")
            found = song.map { SongOrder.Found(song: $0, artistID: f.artistId, album: f.collectionName, genre: f.primaryGenreName) }
        }
    }
}

/// Keeps this phone under Apple's limit of about 20 requests a minute.
struct RequestBudget: Sendable, Hashable {
    static let window: TimeInterval = 60
    static let limit = 18
    private var sent: [Date] = []
    private var blockedSince: Date?

    /// Nil: go ahead, and it's counted. Else how many seconds to wait.
    /// - Parameter reserve: so many must be left for others.
    mutating func take(at now: Date, leaving reserve: Int = 0) -> TimeInterval? {
        // A time in the future: the phone's clock was turned back.
        func isRecent(_ date: Date) -> Bool { date <= now && now.timeIntervalSince(date) < Self.window }
        sent.removeAll { !isRecent($0) }
        if let since = blockedSince {
            if isRecent(since) { return Self.window - now.timeIntervalSince(since) }
            blockedSince = nil
        }
        let over = sent.count - (Self.limit - reserve)
        if over >= 0, sent.indices.contains(over) { return Self.window - now.timeIntervalSince(sent[over]) }
        sent.append(now)
        return nil
    }

    /// Apple said it was too much all the same. Returns how long to wait.
    mutating func refused(at now: Date) -> TimeInterval {
        blockedSince = now
        return Self.window
    }
}
