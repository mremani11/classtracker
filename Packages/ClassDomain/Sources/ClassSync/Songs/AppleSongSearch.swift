import Foundation
import ClassDomain

/// `SongSearching` on Apple's iTunes Search API: no key, no account. What is sent is the search text (or a song's
/// id) and the phone's region, nothing else; the app's `fetch` adds no cookies.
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
    /// Recent searches, so typing back and forth asks once.
    private var kept: [String: (at: Date, songs: [Song])] = [:]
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

    public func search(_ text: String) async throws -> [Song] {
        let term = Self.term(text)
        guard !term.isEmpty else { return [] }
        let key = "\(country)|\(term.lowercased())"
        if let old = kept[key], abs(now().timeIntervalSince(old.at)) < Self.keepsAnswersFor { return old.songs }
        let found = try await load("search", [("term", term), ("media", "music"), ("entity", "song"),
                                              ("limit", "\(Self.maxResults)")])
        let songs = SongOrder.copiesLast(found, typed: term)
        if kept.count >= Self.maxKeptAnswers, let oldest = kept.min(by: { $0.value.at < $1.value.at })?.key {
            kept[oldest] = nil
        }
        kept[key] = (now(), songs)
        return songs
    }

    public func song(id: Int) async throws -> Song? {
        guard id > 0 else { return nil }
        return try await load("lookup", [("id", "\(id)"), ("entity", "song")]).first { $0.song.id == id }?.song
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

    private func load(_ path: String, _ query: [(String, String)]) async throws -> [SongOrder.Found] {
        let country = self.country
        guard let url = Self.url(path, query + [("country", country)]) else { throw SongSearchError.unavailable }
        if let wait = budget.take(at: now()) { throw SongSearchError.tooManyRequests(retryIn: wait) }
        let answer = try await get(url)
        switch answer.status {
        case 200:
            guard let found = Self.found(in: answer.data) else { throw SongSearchError.unavailable }
            return found
        case 400 where country != Self.defaultRegion:   // no store there
            refusedRegions.insert(country)
            return try await load(path, query)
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
    static func found(in data: Data) -> [SongOrder.Found]? {
        (try? JSONDecoder().decode(Answer.self, from: data))?.results.compactMap(\.found)
    }

    private struct Answer: Decodable { var results: [Row] }

    private struct Row: Decodable {
        let found: SongOrder.Found?

        private struct Fields: Decodable {
            var kind: String?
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
            guard let f = try? Fields(from: decoder), f.kind == "song" else {
                found = nil
                return
            }
            let song = Song(id: f.trackId, title: f.trackName, artist: f.artistName, link: f.trackViewUrl,
                            preview: f.previewUrl, artwork: f.artworkUrl100,
                            isExplicit: f.trackExplicitness == "explicit", isClean: f.trackExplicitness == "cleaned")
            found = song.map { SongOrder.Found(song: $0, album: f.collectionName, genre: f.primaryGenreName) }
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
    mutating func take(at now: Date) -> TimeInterval? {
        // A time in the future: the phone's clock was turned back.
        func isRecent(_ date: Date) -> Bool { date <= now && now.timeIntervalSince(date) < Self.window }
        sent.removeAll { !isRecent($0) }
        if let since = blockedSince {
            if isRecent(since) { return Self.window - now.timeIntervalSince(since) }
            blockedSince = nil
        }
        if sent.count >= Self.limit, let first = sent.first { return Self.window - now.timeIntervalSince(first) }
        sent.append(now)
        return nil
    }

    /// Apple said it was too much all the same. Returns how long to wait.
    mutating func refused(at now: Date) -> TimeInterval {
        blockedSince = now
        return Self.window
    }
}
