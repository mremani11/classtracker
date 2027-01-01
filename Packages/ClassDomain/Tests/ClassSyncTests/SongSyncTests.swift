import XCTest
import ClassDomain
@testable import ClassSync

/// Songs below the screens: Apple's answers, the request limit, the made-up search, and posts waiting for the server.
final class SongSyncTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_523_200)   // Thu 17 Dec 2026, 16:00 UTC

    /// Stands in for Apple, and for the clock.
    private final class Apple: @unchecked Sendable {
        private let lock = NSLock()
        private let answer: @Sendable (URL) throws -> (Data, Int)
        private var _asked: [URL] = [], _time: Date
        init(_ time: Date, _ answer: @escaping @Sendable (URL) throws -> (Data, Int)) {
            _time = time
            self.answer = answer
        }
        var asked: [URL] { lock.withLock { _asked } }
        var time: Date { lock.withLock { _time } }
        func wait(_ seconds: TimeInterval) { lock.withLock { _time += seconds } }
        func ask(_ url: URL) throws -> (Data, Int) {
            lock.withLock { _asked.append(url) }
            return try answer(url)
        }
    }

    private func client(_ apple: Apple, region: String? = "CA") -> AppleSongSearch {
        AppleSongSearch(region: { region }, now: { apple.time }, fetch: { url, _ in
            let (data, status) = try apple.ask(url)
            return (data: data, status: status)
        })
    }

    private static func row(_ id: Int, _ more: String = "", title: String? = nil, by artist: String = "Band", _ artistID: Int = 1) -> String {
        """
        {"wrapperType":"track","kind":"song","trackId":\(id),"trackName":"\(title ?? "Song \(id)")","artistName":"\(artist)","artistId":\(artistID),
         "trackViewUrl":"https://music.apple.com/ca/album/x/1?i=\(id)&uo=4"\(more)}
        """
    }
    private static func answer(_ rows: [String]) -> Data { Data("\n\n{\"resultCount\":\(rows.count),\"results\":[\(rows.joined(separator: ","))]}".utf8) }
    private static let preview = #","previewUrl":"https://audio-ssl.itunes.apple.com/a.m4a""#

    private static func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    private func assertThrows(_ wanted: SongSearchError, _ action: () async throws -> Void) async {
        do {
            try await action()
            XCTFail("should throw \(wanted)")
        } catch { XCTAssertEqual(error as? SongSearchError, wanted) }
    }

    // MARK: Apple

    func testASearchSendsOnlyTheTextAndTheRegion() async throws {
        let apple = Apple(now) { _ in (Self.answer([]), 200) }
        let songs = try await client(apple).search("  C+C &  more ")
        XCTAssertEqual(songs, [])
        let url = try XCTUnwrap(apple.asked.first), count = apple.asked.count
        XCTAssertTrue(apple.asked.allSatisfy { $0.host == "itunes.apple.com" && $0.scheme == "https" })
        XCTAssertEqual(apple.asked.map { Self.query($0)["term"] }, ["C+C & more", "C+C & more", "c", "more"], "only what was typed, or a part of it")
        XCTAssertEqual(Self.query(apple.asked[1]), ["term": "C+C & more", "media": "music", "entity": "musicArtist", "limit": "10", "country": "CA"])
        XCTAssertTrue(url.absoluteString.contains("term=C%2BC%20%26%20more"), url.absoluteString)
        XCTAssertEqual(Self.query(url), ["term": "C+C & more", "media": "music", "entity": "song", "limit": "25", "country": "CA"])
        let nothing = try await client(apple).search("  \n")
        XCTAssertEqual(nothing, [])
        XCTAssertEqual(apple.asked.count, count, "nothing typed, nothing asked")
    }

    func testTheAnswerIsReadSongBySong() async throws {
        let apple = Apple(now) { _ in
            (Self.answer([
                Self.row(1, Self.preview + #","trackExplicitness":"explicit","artworkUrl100":"https://is1-ssl.mzstatic.com/a/100x100bb.jpg""#),
                Self.row(2, #","trackExplicitness":"cleaned""#),
                Self.row(3, #","previewUrl":"https://evil.com/a.m4a""#),
                #"{"kind":"song","trackId":4}"#, #"{"kind":"music-video"}"#, "5",
            ]), 200)
        }
        let songs = try await client(apple).search("x")
        XCTAssertEqual(songs.map(\.id), [1, 2, 3], "what isn't a whole song is skipped")
        XCTAssertEqual(songs.map(\.isExplicit), [true, false, false])
        XCTAssertEqual(songs.map(\.isClean), [false, true, false])
        XCTAssertEqual(songs.map { $0.previewLink != nil }, [true, false, false])
        XCTAssertEqual(songs[0].artwork?.absoluteString, "https://is1-ssl.mzstatic.com/a/150x150bb.jpg")
    }

    func testTheSameSearchIsAskedOnceForAWhile() async throws {
        let apple = Apple(now) { _ in (Self.answer([Self.row(1)]), 200) }
        let search = client(apple)
        for text in ["ocean", " Ocean "] { _ = try await search.search(text) }
        XCTAssertEqual(apple.asked.map { Self.query($0)["entity"] }, ["song", "musicArtist"])
        apple.wait(AppleSongSearch.keepsAnswersFor + 1)
        _ = try await search.search("ocean")
        XCTAssertEqual(apple.asked.count, 4)
    }

    func testTooManySearchesWaitBeforeAppleSaysSo() async throws {
        let apple = Apple(now) { _ in (Self.answer([Self.row(99)]), 200) }
        let search = client(apple)
        for n in 0..<14 { _ = try await search.search("\(n)") }
        XCTAssertEqual(apple.asked.count, RequestBudget.limit)
        XCTAssertEqual(apple.asked.filter { Self.query($0)["entity"] == "song" }.count, 14, "the other four looked for an artist, until half was used")
        apple.wait(20)
        await assertThrows(.tooManyRequests(retryIn: 40)) { _ = try await search.search("more") }
        XCTAssertEqual(apple.asked.count, RequestBudget.limit)
        apple.wait(41)
        _ = try await search.search("more")
        XCTAssertEqual(apple.asked.count, RequestBudget.limit + 2, "the song, and an artist")
    }

    func testAppleSayingTooManyIsLeftAloneForAMinute() async throws {
        for status in [403, 429] {
            let apple = Apple(now) { _ in (Data(), status) }
            let search = client(apple)
            await assertThrows(.tooManyRequests(retryIn: 60)) { _ = try await search.search("a") }
            apple.wait(45)
            await assertThrows(.tooManyRequests(retryIn: 15)) { _ = try await search.search("a") }
            XCTAssertEqual(apple.asked.count, 1)
        }
    }

    func testNoConnectionAndNonsenseAreSaidApart() async throws {
        struct Lost: Error {}
        let offline = Apple(now) { _ in throw Lost() }
        await assertThrows(.offline) { _ = try await self.client(offline).search("a") }
        for (data, status) in [(Data("<html>".utf8), 200), (Data(), 500)] {
            let apple = Apple(now) { _ in (data, status) }
            await assertThrows(.unavailable) { _ = try await self.client(apple).search("a") }
        }
        let stopped = Apple(now) { _ in throw CancellationError() }
        do {
            _ = try await client(stopped).search("a")
            XCTFail("should throw")
        } catch { XCTAssertTrue(error is CancellationError, "typing went on: nothing to say") }
    }

    func testARegionWithoutAStoreUsesAnother() async throws {
        // By a title of three words: one request each.
        let apple = Apple(now) { $0.absoluteString.contains("country=US") ? (Self.answer([Self.row(1, "", title: "a b c d")]), 200) : (Data(), 400) }
        let strange = client(apple, region: "ZZ")
        for text in ["a b c", "a b c d"] {
            let songs = try await strange.search(text)
            XCTAssertEqual(songs.count, 1)
        }
        XCTAssertEqual(apple.asked.map { Self.query($0)["country"] }, ["ZZ", "US", "US"])
        for region in [nil, "001", "É!"] { _ = try await client(apple, region: region).search("a b c") }
        XCTAssertEqual(apple.asked.suffix(3).map { Self.query($0)["country"] }, ["US", "US", "US"])
    }

    func testAStalePreviewIsLookedUpAgain() async throws {
        let apple = Apple(now) { _ in (Self.answer([Self.row(9, Self.preview)]), 200) }
        let old = try XCTUnwrap(PostSong(id: 9, title: "Song", artist: "Band", link: "https://music.apple.com/ca/album/1",
                                         preview: "https://audio-ssl.itunes.apple.com/gone.m4a", start: 5, isExplicit: false))
        let service = client(apple)
        let stored = try await service.audioURL(for: old), fresh = try await service.freshAudioURL(for: old)
        if SongPlayback.isOn {
            XCTAssertEqual(stored, old.previewLink)
            XCTAssertEqual(fresh?.absoluteString, "https://audio-ssl.itunes.apple.com/a.m4a")
            XCTAssertEqual(Self.query(try XCTUnwrap(apple.asked.first)), ["id": "9", "entity": "song", "country": "CA"])
        } else {
            XCTAssertNil(stored)
            XCTAssertNil(fresh)
        }
        let other = try await service.song(id: 10)
        XCTAssertNil(other, "not in this region")
    }

    func testACoverIsLoadedOnceAndOnlyFromApple() async throws {
        let apple = Apple(now) { url in
            if url.host == "itunes.apple.com" { return (Self.answer([Self.row(1)]), 200) }
            if url.path.contains("long") { return (Data(count: AppleSongSearch.maxAnswerBytes + 1), 200) }
            return url.path.contains("gone") ? (Data(), 404) : (Data([1, 2]), 200)
        }
        let service = client(apple)
        let cover = try XCTUnwrap(URL(string: "https://is1-ssl.mzstatic.com/a/150x150bb.jpg"))
        for _ in 0..<2 {
            let data = try await service.coverData(for: cover)
            XCTAssertEqual(data, Data([1, 2]))
        }
        XCTAssertEqual(apple.asked, [cover])
        for bad in ["https://evil.com/a/150x150bb.jpg", "https://is1-ssl.mzstatic.com/a.jpg",
                    "https://is1-ssl.mzstatic.com/a/9999x9999bb.jpg", "https://is1-ssl.mzstatic.com/gone/150x150bb.jpg",
                    "https://is1-ssl.mzstatic.com/long/150x150bb.jpg"] {
            let link = try XCTUnwrap(URL(string: bad))
            await assertThrows(.unavailable) { _ = try await service.coverData(for: link) }
        }
        XCTAssertEqual(apple.asked.dropFirst().map(\.path), ["/gone/150x150bb.jpg", "/long/150x150bb.jpg"], "the others aren't even asked for")
        for n in 0..<RequestBudget.limit + 5 {
            _ = try await service.coverData(for: try XCTUnwrap(URL(string: "https://is1-ssl.mzstatic.com/\(n)/450x450bb.jpg")))
        }
        let song = try await service.song(id: 1)
        XCTAssertNotNil(song, "covers don't use up the searches")
    }

    func testKeptCoversAreBoundedByTheirSize() async throws {
        let size = AppleSongSearch.maxAnswerBytes, fit = AppleSongSearch.maxKeptCoverBytes / size
        let apple = Apple(now) { _ in (Data(count: size), 200) }
        let service = client(apple)
        func load(_ n: Int) async throws {
            _ = try await service.coverData(for: try XCTUnwrap(URL(string: "https://is1-ssl.mzstatic.com/\(n)/150x150bb.jpg")))
        }
        for n in 0...fit { try await load(n) }   // one too many
        for n in 1...fit { try await load(n) }
        XCTAssertEqual(apple.asked.count, fit + 1, "the newest are kept")
        try await load(0)
        XCTAssertEqual(apple.asked.count, fit + 2, "the oldest went")
    }

    func testTheWordsWhenASearchFails() {
        XCTAssertEqual(SongSearchError.offline.message, "You’re offline, so songs can’t be searched.")
        for error in [SongSearchError.unavailable, .tooManyRequests(retryIn: 5)] {
            XCTAssertEqual(error.message, "Songs can’t be searched right now.")
            XCTAssertEqual(error.hint, "You can post the photo without one.")
        }
    }

    /// `SongOrder` has the rule; here that the search uses it, with the album and the genre of the answer.
    func testCopiesComeAfterTheOthers() async throws {
        let apple = Apple(now) { _ in
            (Self.answer([Self.row(1, #","primaryGenreName":"Karaoke""#), Self.row(2, #","collectionName":"Lullaby Renditions of Band""#),
                          Self.row(3, #","collectionName":"Album","primaryGenreName":"Pop""#), Self.row(4)]), 200)
        }
        let service = client(apple)
        let plain = try await service.search("song"), karaoke = try await service.search("song karaoke")
        XCTAssertEqual(plain.map(\.id), [3, 4, 1, 2])
        XCTAssertEqual(karaoke.map(\.id), [1, 3, 4, 2])
        let one = try await service.song(id: 2)
        XCTAssertEqual(one?.id, 2)
    }

    // MARK: An artist's songs

    /// Knows "Ona", whose songs the song search doesn't find, and "Onavale".
    private func ona(_ failing: @escaping @Sendable (URL) -> Int? = { _ in nil }) -> Apple {
        Apple(now) { url in
            if let status = failing(url) { return (Data(), status) }
            let text = url.absoluteString
            if text.contains("lookup"), text.contains("id=7&") {
                return (Self.answer([#"{"wrapperType":"artist","artistType":"Artist","artistName":"Ona","artistId":7}"#,
                                     Self.row(71, title: "Paper Boats", by: "Ona", 7), Self.row(72, title: "Do Laporte", by: "Ona", 7)]), 200)
            }
            if text.contains("musicArtist") {
                // Apple doesn't know the artist when the title is typed with it.
                guard text.contains("term=ona&") else { return (Self.answer([]), 200) }
                return (Self.answer([#"{"wrapperType":"artist","artistName":"Onavale","artistId":8}"#,
                                     #"{"wrapperType":"artist","artistName":"ONA","artistId":7}"#,
                                     #"{"wrapperType":"artist","artistName":"Ona","artistId":9}"#]), 200)
            }
            return (Self.answer(text.contains("term=ona&") ? [Self.row(1, title: "Onaland"), Self.row(2)] : []), 200)
        }
    }

    func testAnArtistsSongsAreFoundByName() async throws {
        let apple = ona(), early = Early()
        let songs = try await client(apple).search("ona") { await early.add($0) }.songs
        XCTAssertEqual(songs.map(\.id), [71, 72, 1, 2])
        let first = await early.songs
        XCTAssertEqual(first.map { $0.map(\.id) }, [[1, 2]], "in case the rest takes long")
        XCTAssertEqual(apple.asked.map(\.path), ["/search", "/search", "/lookup"])
        XCTAssertEqual(Self.query(try XCTUnwrap(apple.asked.last)), ["id": "7", "entity": "song", "limit": "200", "country": "CA"])
    }

    func testAnArtistWithATitleIsFoundWhenTheSearchFindsNothing() async throws {
        for (typed, most) in [("ona do laporte", 4), ("Do Laporte ona", 5), ("do laporte by Ona", 5)] {
            let apple = ona(), early = Early()
            let songs = try await client(apple).search(typed) { await early.add($0) }.songs
            XCTAssertEqual(songs.map(\.id), [72], typed)
            XCTAssertLessThanOrEqual(apple.asked.count, most, typed)
            let first = await early.songs
            XCTAssertEqual(first, [], "nothing to show yet")
        }
    }

    func testWhatWasFoundStaysWhenLookingFurtherFails() async throws {
        struct Lost: Error {}
        for status in [403, 500, 0] {
            for part in ["musicArtist", "lookup"] {
                let apple = ona { $0.absoluteString.contains(part) ? status : nil }
                let songs = try await client(apple).search("ona")
                XCTAssertEqual(songs.map(\.id), [1, 2], "\(part) \(status)")
            }
        }
        let offline = Apple(now) { url in
            if url.absoluteString.contains("musicArtist") { throw Lost() }
            return (Self.answer([Self.row(1)]), 200)
        }
        let songs = try await client(offline).search("ona")
        XCTAssertEqual(songs.map(\.id), [1])
    }

    /// It is looked for again once there is room, without asking for the songs again.
    func testLookingFurtherLeavesRoomForSearches() async throws {
        let apple = ona(), search = client(apple)
        let used = RequestBudget.limit - AppleSongSearch.keptForSearches
        for n in 0..<used { _ = try await search.song(id: 1000 + n) }
        let few = try await search.search("ona") { _ in }
        XCTAssertEqual(few.songs.map(\.id), [1, 2])
        XCTAssertTrue(few.isCutShort)
        XCTAssertEqual(apple.asked.count, used + 1, "no artist is looked for")
        apple.wait(61)
        let all = try await search.search("ona") { _ in }
        XCTAssertEqual(all.songs.map(\.id), [71, 72, 1, 2])
        XCTAssertFalse(all.isCutShort)
        XCTAssertEqual(apple.asked.count, used + 3)
    }

    /// Typing on after an artist's name: their songs are kept, so only the search itself is asked.
    func testTypingOnAfterAnArtistNeedsOneRequest() async throws {
        let apple = ona(), search = client(apple)
        _ = try await search.search("ona")
        while apple.asked.count < RequestBudget.limit - 1 { _ = try await search.song(id: 1000) }
        let songs = try await search.search("ona do laporte")
        XCTAssertEqual(songs.map(\.id), [72])
        XCTAssertEqual(apple.asked.count, RequestBudget.limit)
    }

    /// The first word is an artist whose songs can't be loaded, or not any more; the last one's are kept.
    func testKeptAnswersAreUsedAfterAFailure() async throws {
        for isFull in [false, true] {
            let apple = Apple(now) { url in
                let query = Self.query(url)
                if query["id"] == "5" { return (Data(), 500) }
                if url.path == "/lookup" {
                    return (Self.answer(query["id"] == "7" ? [Self.row(73, title: "Bea Blue", by: "Ona", 7)] : []), 200)
                }
                guard query["entity"] == "musicArtist" else { return (Self.answer([]), 200) }
                switch query["term"] {
                case "bea": return (Self.answer([#"{"wrapperType":"artist","artistName":"Bea","artistId":5}"#]), 200)
                case "ona": return (Self.answer([#"{"wrapperType":"artist","artistName":"Ona","artistId":7}"#]), 200)
                default: return (Self.answer([]), 200)
                }
            }
            let search = client(apple)
            _ = try await search.search("ona")
            await assertThrows(.unavailable) { _ = try await search.search("bea") }
            while isFull, apple.asked.count < RequestBudget.limit - 1 { _ = try await search.song(id: 1000) }
            let songs = try await search.search("bea blue ona")
            XCTAssertEqual(songs.map(\.id), [73], isFull ? "refused" : "failed")
        }
    }

    /// Several searches in the same minute, then one that Apple's song search has nothing for.
    func testASearchThatFindsNothingMayAskMore() async throws {
        let apple = ona(), search = client(apple)
        for n in 0..<14 { _ = try await search.song(id: 1000 + n) }
        let songs = try await search.search("ona do laporte")
        XCTAssertEqual(songs.map(\.id), [72])
    }

    /// "No songs" is only said when everything was looked through.
    func testALookupCutShortIsNotNoSongs() async throws {
        let apple = ona(), search = client(apple)
        for n in 0..<15 { _ = try await search.song(id: 1000 + n) }
        await assertThrows(.tooManyRequests(retryIn: 60)) { _ = try await search.search("ona do laporte") }
        apple.wait(61)
        let songs = try await search.search("ona do laporte")
        XCTAssertEqual(songs.map(\.id), [72], "searching again searches again")
        let none = try await search.search("zzz yyy")
        XCTAssertEqual(none, [])
        let broken = ona { $0.absoluteString.contains("lookup") ? 500 : nil }
        await assertThrows(.unavailable) { _ = try await self.client(broken).search("ona do laporte") }
    }

    /// On a slow connection it ends, and says that it couldn't look.
    func testALookupEnds() async throws {
        let clock = Apple(now) { _ in (Self.answer([]), 200) }
        let slow = AppleSongSearch(region: { "CA" }, now: { clock.time }, fetch: { url, _ in
            clock.wait(4)
            let (data, status) = try clock.ask(url)
            return (data: data, status: status)
        })
        await assertThrows(.unavailable) { _ = try await slow.search("one two") }
        XCTAssertEqual(clock.asked.count, 3, "the search, and two in the six seconds after it")
    }

    func testAnArtistsSongsStayUnderATitle() async throws {
        let titled = (1...3).map { Self.row($0, title: "Ona Do", by: "Band \($0)", $0) }
        let apple = Apple(now) { url in
            let text = url.absoluteString
            if text.contains("musicArtist") { return (Self.answer([#"{"wrapperType":"artist","artistName":"Ona","artistId":7}"#]), 200) }
            return (Self.answer(text.contains("lookup") ? [Self.row(72, title: "Do Laporte", by: "Ona", 7)] : titled), 200)
        }
        let songs = try await client(apple).search("ona do")
        XCTAssertEqual(songs.map(\.id), [1, 2, 3, 72])
    }

    func testOneSearchAsksOnlySoOften() async throws {
        let apple = Apple(now) { url in
            // Every word is an artist, none has the title, and each has more songs than fit.
            let term = Self.query(url)["term"] ?? ""
            if url.absoluteString.contains("musicArtist") {
                if term.contains(" ") { return (Self.answer([]), 200) }
                return (Self.answer([#"{"wrapperType":"artist","artistName":"\#(term)","artistId":\#(term.count)}"#]), 200)
            }
            return (Self.answer(url.path == "/lookup" ? (1...200).map { Self.row($0) } : [Self.row(300)]), 200)
        }
        let songs = try await client(apple).search("one three fourth")
        XCTAssertEqual(songs.map(\.id), [300])
        XCTAssertEqual(apple.asked.count, 1 + AppleSongSearch.maxExtraRequests)
        XCTAssertTrue(apple.asked.contains { Self.query($0)["sort"] == "recent" }, "the newest are looked through too")
    }

    /// Typing on while the artist is looked up.
    func testTypingOnStopsLookingFurther() async throws {
        let apple = ona { _ in nil }
        let service = AppleSongSearch(region: { "CA" }, now: { apple.time }, fetch: { url, _ in
            let (data, status) = try apple.ask(url)
            if url.absoluteString.contains("musicArtist") { try await Task.sleep(nanoseconds: 30_000_000_000) }
            return (data: data, status: status)
        })
        let typing = Task { try await service.search("ona") }
        for _ in 0..<500 where apple.asked.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        typing.cancel()
        do {
            _ = try await typing.value
            XCTFail("should throw")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(apple.asked.count, 2, "nothing more is asked")
    }

    private actor Early {
        var songs: [[Song]] = []
        func add(_ more: [Song]) { songs.append(more) }
    }

    // MARK: Made up

    /// The app's search: real songs from Apple, and nothing about a made-up one ever goes there.
    func testAppleIsAskedForEverySongButTheMadeUpOnes() async throws {
        let more = Self.preview + #","artworkUrl100":"https://is1-ssl.mzstatic.com/a/100x100bb.jpg""#
        let apple = Apple(now) { url in
            url.host == "itunes.apple.com" ? (Self.answer([Self.row(10, more, title: "Front Row Seat")]), 200) : (Data([7]), 200)
        }
        let service = RealSongSearch(apple: client(apple))
        for song in FakeSongSearch.catalogue {
            XCTAssertTrue(FakeSongSearch.isMadeUp(PostSong(song)))
            for artwork in [song.artwork, song.largeArtwork].compactMap({ $0 }) {
                let cover = try await service.coverData(for: artwork)
                XCTAssertEqual(cover.prefix(2), Data("BM".utf8), song.title)
            }
            let file = try await service.audioURL(for: PostSong(song))
            XCTAssertEqual(file?.isFileURL, song.previewLink == nil ? nil : true, song.title)
            let again = try await service.song(id: song.id)
            XCTAssertNil(again)
        }
        XCTAssertEqual(apple.asked, [])

        let found = try await service.search("front row seat")
        XCTAssertEqual(found.map(\.id), [10], "typing a made-up song's name finds real ones")
        let real = try XCTUnwrap(found.first), post = PostSong(real)
        XCTAssertFalse(FakeSongSearch.isMadeUp(post))
        let audio = try await service.audioURL(for: post), fresh = try await service.freshAudioURL(for: post)
        XCTAssertEqual(audio, real.previewLink)
        XCTAssertEqual(fresh, real.previewLink)
        let cover = try await service.coverData(for: try XCTUnwrap(post.artwork))
        XCTAssertEqual(cover, Data([7]))
        XCTAssertEqual(apple.asked.map(\.path), ["/search", "/lookup", "/a/150x150bb.jpg"])
    }

    /// A shared post with a made-up song's number or name stays what its links say.
    func testAPostIsMadeUpOnlyByItsLinks() async throws {
        let apple = Apple(now) { _ in (Self.answer([]), 200) }, service = RealSongSearch(apple: client(apple))
        let post = try XCTUnwrap(PostSong(id: 1, title: "Front Row", artist: "The Early Birds",
                                          link: "https://music.apple.com/ca/album/x/1?i=1",
                                          preview: "https://audio-ssl.itunes.apple.com/a.m4a", start: 0, isExplicit: false))
        XCTAssertFalse(FakeSongSearch.isMadeUp(post))
        let audio = try await service.audioURL(for: post), fresh = try await service.freshAudioURL(for: post)
        XCTAssertEqual(audio, post.previewLink)
        XCTAssertNil(fresh, "no made-up tone in the place of a real song")
        let stored = try JSONDecoder().decode(PostSong.self, from: JSONEncoder().encode(FakeSongSearch.seeded(0)))
        XCTAssertTrue(FakeSongSearch.isMadeUp(stored), "also after it was stored")
    }

    func testTheMadeUpSearchNeedsNoNetwork() async throws {
        let fake = FakeSongSearch()
        let all = try await fake.search("song"), none = try await fake.search("zzz"), blank = try await fake.search(" ")
        XCTAssertEqual(all, FakeSongSearch.catalogue)
        XCTAssertEqual(none + blank, [])
        XCTAssertTrue(all.contains { $0.previewLink == nil })
        XCTAssertTrue(all.contains { $0.artwork == nil })
        XCTAssertTrue(all.contains(where: \.isExplicit))
        XCTAssertTrue(all.contains(where: \.isClean))
        for song in all {
            let found = try await fake.song(id: song.id)
            XCTAssertEqual(found, song)
            if let artwork = song.artwork {
                let cover = try await fake.coverData(for: artwork)
                XCTAssertEqual(cover.prefix(2), Data("BM".utf8))
                XCTAssertEqual(cover.count, 54 + (MadeUpCover.side * 3 + 2) * MadeUpCover.side)
            }
            guard let preview = song.previewLink else { continue }
            let file = try await fake.audioURL(for: preview)
            XCTAssertTrue(file.isFileURL)
            let data = try Data(contentsOf: file)
            XCTAssertEqual(data.prefix(4), Data("RIFF".utf8))
            XCTAssertEqual(data.count, 44 + Int(FakeSongSearch.length(song.id)) * MadeUpTone.rate * 2)
        }
        await assertThrows(.offline) { _ = try await FakeSongSearch(failure: .offline).search("song") }
    }

    func testTheSeededCrewHasPhotosWithAndWithoutASong() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let posts = SeedData.crews(now: now, calendar: calendar, count: 2).flatMap(\.posts)
        XCTAssertTrue(posts.contains { $0.song != nil })
        XCTAssertTrue(posts.contains { $0.song == nil })
    }

    // MARK: Posting

    func testAPhotoTakesItsSongToTheFeed() async throws {
        let now = self.now, me = Member(id: "a", displayName: "A"), song = FakeSongSearch.seeded(1)
        for crew in ["one", "two"] {
            let sync = FakeSync(currentMember: me, group: FriendGroup(id: crew, name: crew, memberIDs: ["a"], agreement: ""),
                                members: [me], calendar: Calendar(identifier: .gregorian), now: { now })
            _ = try await sync.publishPhoto(Data([1]), metadata: PhotoMetadata(takenAt: now, caption: "hi", song: song))
            let posts = await sync.snapshot().posts
            XCTAssertEqual(posts.map(\.song), [song], crew)
        }
    }

    private func waiting(hasPost: Bool = true) -> PendingWrite {
        PendingWrite(photoID: "a_1", metadata: PhotoMetadata(sessionID: "s", takenAt: now, caption: "hi", song: FakeSongSearch.seeded(0)),
                     hasPost: hasPost)
    }

    /// First without the song, then without the selfie too, then once more.
    func testARefusedSongIsLeftOutFirst() throws {
        XCTAssertNil(waiting().songLeftOut)
        XCTAssertTrue(waiting().keepsSelfie)
        var write = waiting(), tries: [PendingWrite] = []
        while case .resend(let next) = write.next(after: .missing) {
            tries.append(next)
            write = try JSONDecoder().decode(PendingWrite.self, from: JSONEncoder().encode(next))   // relaunched
            XCTAssertEqual(write, next)
        }
        XCTAssertEqual(tries.map(\.tries), [2, 3, 4])
        XCTAssertEqual(tries.map(\.keepsSelfie), [true, false, false])
        XCTAssertEqual(tries.map(\.id), ["a_1", "a_1", "a_1"], "never a second post")
        for next in tries {
            XCTAssertEqual(next.payload, .photo(metadata: PhotoMetadata(sessionID: "s", takenAt: now, caption: "hi"), hasPost: true))
            XCTAssertEqual(next.songLeftOut, "Front Row")
        }
        XCTAssertEqual(write.next(after: .missing), .giveUp)
    }

    /// Not there at launch, and nobody heard a refusal: whole once more, and only then as if it was refused.
    func testASongNobodyRefusedIsSentOnceMore() throws {
        guard case .resend(let whole) = waiting().next(after: .missing, refused: false) else { return XCTFail("send again") }
        XCTAssertEqual(whole.payload, waiting().payload)
        XCTAssertEqual(whole.id, "a_1")
        XCTAssertEqual(whole.tries, 1)
        XCTAssertNil(whole.songLeftOut)
        XCTAssertTrue(whole.keepsSelfie)
        let relaunched = try JSONDecoder().decode(PendingWrite.self, from: JSONEncoder().encode(whole))
        XCTAssertEqual(relaunched, whole)
        for refused in [true, false] {
            guard case .resend(let next) = relaunched.next(after: .missing, refused: refused) else { return XCTFail("send again") }
            XCTAssertEqual(next.songLeftOut, "Front Row", "bounded")
        }
        guard case .resend(let bare) = waiting(hasPost: false).next(after: .missing, refused: false) else { return XCTFail("send again") }
        XCTAssertEqual(bare.tries, 2, "without a song nothing changed")
    }

    func testOtherAnswersDontCostTheSong() {
        XCTAssertEqual(waiting().next(after: .unknown), .wait)
        XCTAssertEqual(waiting().next(after: .stored), .done)
        guard case .askAgain(let asked) = waiting().next(after: .denied) else { return XCTFail("ask again") }
        XCTAssertEqual(asked.payload, waiting().payload, "not a member (any more): that's not about the song")
        XCTAssertNil(asked.songLeftOut)
        XCTAssertNil(waiting(hasPost: false).retried.songLeftOut, "no post, no song")
    }

    /// A song this build can't read must not cost the photos that wait with it.
    func testWaitingPhotosSurviveAnUnreadableSong() throws {
        var all = PendingWrites()
        all.put(waiting())
        XCTAssertEqual(try JSONDecoder().decode(PendingWrites.self, from: JSONEncoder().encode(all)), all)
        let text = String(decoding: try JSONEncoder().encode(all), as: UTF8.self)
        let broken = text.replacingOccurrences(of: "\"Front Row\"", with: "5")
        XCTAssertNotEqual(broken, text)
        let read = try JSONDecoder().decode(PendingWrites.self, from: Data(broken.utf8))
        XCTAssertEqual(read.entries.map(\.payload), [.photo(metadata: PhotoMetadata(sessionID: "s", takenAt: now, caption: "hi"), hasPost: true)])
    }
}
