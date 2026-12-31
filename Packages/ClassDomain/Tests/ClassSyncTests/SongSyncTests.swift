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

    private static func row(_ id: Int, _ more: String = "") -> String {
        """
        {"wrapperType":"track","kind":"song","trackId":\(id),"trackName":"Song \(id)","artistName":"Band",
         "trackViewUrl":"https://music.apple.com/ca/album/x/1?i=\(id)&uo=4"\(more)}
        """
    }
    private static func answer(_ rows: [String]) -> Data { Data("\n\n{\"resultCount\":\(rows.count),\"results\":[\(rows.joined(separator: ","))]}".utf8) }
    private static let preview = #","previewUrl":"https://audio-ssl.itunes.apple.com/a.m4a""#

    private func query(_ url: URL) -> [String: String] {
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
        let url = try XCTUnwrap(apple.asked.first)
        XCTAssertEqual(url.host, "itunes.apple.com")
        XCTAssertEqual(url.scheme, "https")
        XCTAssertTrue(url.absoluteString.contains("term=C%2BC%20%26%20more"), url.absoluteString)
        XCTAssertEqual(query(url), ["term": "C+C & more", "media": "music", "entity": "song", "limit": "25", "country": "CA"])
        let nothing = try await client(apple).search("  \n")
        XCTAssertEqual(nothing, [])
        XCTAssertEqual(apple.asked.count, 1, "nothing typed, nothing asked")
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
        XCTAssertEqual(apple.asked.count, 1)
        apple.wait(AppleSongSearch.keepsAnswersFor + 1)
        _ = try await search.search("ocean")
        XCTAssertEqual(apple.asked.count, 2)
    }

    func testTooManySearchesWaitBeforeAppleSaysSo() async throws {
        let apple = Apple(now) { _ in (Self.answer([]), 200) }
        let search = client(apple)
        for n in 0..<RequestBudget.limit { _ = try await search.search("\(n)") }
        apple.wait(20)
        await assertThrows(.tooManyRequests(retryIn: 40)) { _ = try await search.search("more") }
        XCTAssertEqual(apple.asked.count, RequestBudget.limit)
        apple.wait(41)
        _ = try await search.search("more")
        XCTAssertEqual(apple.asked.count, RequestBudget.limit + 1)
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
        let apple = Apple(now) { $0.absoluteString.contains("country=US") ? (Self.answer([Self.row(1)]), 200) : (Data(), 400) }
        let strange = client(apple, region: "ZZ")
        for text in ["a", "b"] {
            let songs = try await strange.search(text)
            XCTAssertEqual(songs.count, 1)
        }
        XCTAssertEqual(apple.asked.map { query($0)["country"] }, ["ZZ", "US", "US"])
        for region in [nil, "001", "É!"] { _ = try await client(apple, region: region).search("a") }
        XCTAssertEqual(apple.asked.suffix(3).map { query($0)["country"] }, ["US", "US", "US"])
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
            XCTAssertEqual(query(try XCTUnwrap(apple.asked.first)), ["id": "9", "entity": "song", "country": "CA"])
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

    // MARK: Made up

    /// The app's search: real songs from Apple, and nothing about a made-up one ever goes there.
    func testAppleIsAskedForEverySongButTheMadeUpOnes() async throws {
        let more = Self.preview + #","artworkUrl100":"https://is1-ssl.mzstatic.com/a/100x100bb.jpg""#
        let apple = Apple(now) { url in
            url.host == "itunes.apple.com" ? (Self.answer([Self.row(10, more)]), 200) : (Data([7]), 200)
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

        let found = try await service.search("front row")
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
