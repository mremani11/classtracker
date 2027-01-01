import XCTest
@testable import ClassDomain

/// Which artist was meant by what was typed, and where that artist's songs go. The names are made up, in the shape
/// of searches that failed in December 2026.
final class ArtistSongsTests: XCTestCase {
    private typealias Artist = ArtistSongs.Artist

    private func song(_ id: Int, _ title: String, _ artist: String, _ artistID: Int = 1, isClean: Bool = false) throws -> SongOrder.Found {
        SongOrder.Found(song: try XCTUnwrap(Song(id: id, title: title, artist: artist, link: "https://music.apple.com/ca/album/x/1?i=\(id)",
                                                 isClean: isClean)), artistID: artistID)
    }

    private func match(_ typed: String, _ names: String...) -> ArtistSongs.Match? {
        ArtistSongs.artist(in: names.enumerated().map { Artist(id: $0.offset, name: $0.element) }, typed: typed)
    }

    // MARK: Who

    func testAnArtistIsFoundInPartOfWhatWasTyped() {
        for typed in ["ona do laporte", "Do Laporte Ona", "do laporte by ona", "Óna - Do Laporte"] {
            let found = match(typed, "Onavale", "Ona", "ONA")
            XCTAssertEqual(found?.artist.id, 1, typed)
            XCTAssertEqual(found?.rest, ["do", "laporte"], typed)
            XCTAssertEqual(found?.isExact, true, typed)
        }
        XCTAssertNil(match("do laporte", "Ona"))
        XCTAssertNil(match("one two", "", "!!!"))
    }

    func testANameWithOrWithoutSpacesAndSigns() {
        for (typed, name) in [("tin fox", "tinfox"), ("tinfox", "Tin Fox"), ("jk wee", "Jk.wee"), ("jkwee", "Jk.wee"), ("sold mice", "$old Mice"),
                              ("lanterns", "The Lanterns"), ("the lanterns", "The Lanterns"), ("zoe", "Zoë")] {
            XCTAssertEqual(match(typed, name)?.isExact, true, typed)
            XCTAssertEqual(match(typed, name)?.rest, [], typed)
        }
    }

    func testANameTypedInPartOrWithAMistake() {
        for typed in ["lanternfi", "lantrenfish", "lanternfsh", "lanternffish", "lantarnfish"] {
            XCTAssertEqual(match(typed, "Lanternfish")?.isExact, false, typed)
            XCTAssertEqual(match("paper boats \(typed)", "Lanternfish")?.rest, ["paper", "boats"], typed)
        }
        for typed in ["lant", "lamps", "fish"] { XCTAssertNil(match(typed, "Lanternfish"), typed) }
        XCTAssertEqual(match("lantern", "Lanternfish", "Lantern")?.artist.id, 1, "a whole name goes first")
        XCTAssertEqual(match("tin fox run", "Tin", "Tin Fox")?.artist.id, 1, "and the longer one")
    }

    func testOneLetterIsNearly() {
        for (a, b) in [("abcde", "abcde"), ("abcde", "abxde"), ("abcde", "abdce"), ("abcde", "abcdef"), ("xabcde", "abcde")] {
            XCTAssertTrue(ArtistSongs.isNearly(a, b), "\(a) \(b)")
            XCTAssertTrue(ArtistSongs.isNearly(b, a), "\(b) \(a)")
        }
        for (a, b) in [("abcd", "abce"), ("abcde", "abxye"), ("abcde", "abcdefg"), ("abcde", "edcba")] {
            XCTAssertFalse(ArtistSongs.isNearly(a, b), "\(a) \(b)")
        }
    }

    func testTheArtistOfTheFoundSongsIsTakenWhenThereAreSeveral() throws {
        let two = try [song(1, "A", "Ona", 7), song(2, "B", "Ona", 7), song(3, "C", "Band", 8)]
        XCTAssertNil(ArtistSongs.artist(in: two, typed: "ona"))
        let three = try two + [song(4, "D", "Ona", 7)]
        XCTAssertEqual(ArtistSongs.artist(in: three, typed: "ona")?.artist, Artist(id: 7, name: "Ona"))
        XCTAssertNil(ArtistSongs.artist(in: three, typed: "band"))
    }

    func testWhichNamesAreAskedFor() {
        XCTAssertEqual(ArtistSongs.names(in: "Ona"), ["Ona"])
        XCTAssertEqual(ArtistSongs.names(in: "Ona do Laporte"), ["Ona do Laporte", "ona", "laporte"])
        XCTAssertEqual(ArtistSongs.names(in: "no no"), ["no no", "no"])
        XCTAssertEqual(ArtistSongs.names(in: "!!!"), ["!!!"])
    }

    // MARK: When

    func testWhenTheSearchIsEnough() throws {
        let both = try [song(1, "Paper Boats (Live)", "Ona & Friends")]
        for typed in ["ona paper boats", "paper boats ona", "paper boats by ona"] {
            XCTAssertEqual(ArtistSongs.need(both, typed: typed), .nothing, typed)
        }
        XCTAssertEqual(ArtistSongs.need(try [song(1, "Paper Boats at Night", "Band")], typed: "paper boats at ni"), .nothing)
        XCTAssertEqual(ArtistSongs.need([], typed: "ona paper boats"), .artist)
        XCTAssertEqual(ArtistSongs.need(try [song(1, "Paper Boats (ona type)", "Band")], typed: "ona paper boats"), .artist)
        XCTAssertEqual(ArtistSongs.need(try [song(1, "Paper Boats (Karaoke Version)", "Ona Karaoke")], typed: "ona paper boats"), .artist,
                       "a copy is not the song")
        XCTAssertEqual(ArtistSongs.need([], typed: "?!"), .nothing)
    }

    // MARK: Which songs

    /// "Hello", which is also an artist's name.
    func testATitleIsNotBuriedByAnArtistOfThatName() throws {
        let titled = try (1...5).map { try song($0, "Morning", "Band \($0)", $0) }
        let theirs = try [song(11, "Dusk", "Morning", 7), song(12, "Dawn", "Morning", 7)], artist = Artist(id: 7, name: "Morning")
        XCTAssertEqual(ArtistSongs.need(titled, typed: "morning"), .onlyBelow)
        XCTAssertEqual(ArtistSongs.list(theirs, by: artist, with: titled, typed: "morning").map(\.song.id), [1, 2, 3, 4, 5, 11, 12])
        let few = Array(titled.prefix(2))
        XCTAssertEqual(ArtistSongs.need(few, typed: "morning"), .artist)
        XCTAssertEqual(ArtistSongs.list(theirs, by: artist, with: few, typed: "morning").map(\.song.id), [11, 12, 1, 2])
    }

    /// "Train Song", with an artist called Train who has other songs with "song" in the title.
    func testATitleThatStartsWithAnArtistIsNotPushedDown() throws {
        let titled = try (1...3).map { try song($0, "Lantern Song", "Band \($0)", $0) }
        let theirs = try [song(11, "Song of Rain", "Lantern", 7), song(12, "Old Song", "Lantern", 7)]
        for typed in ["lantern song", "lantern so"] {
            XCTAssertEqual(ArtistSongs.need(titled, typed: typed), .onlyBelow, typed)
            XCTAssertEqual(ArtistSongs.list(titled: theirs, with: titled, typed: typed, need: .onlyBelow).map(\.song.id), [1, 2, 3, 11, 12], typed)
        }
        // Only one of that name: it stays first, and the others found go below the artist's.
        let few = try [song(5, "Lantern Songs", "Band"), song(1, "Lantern Song", "Band")]
        XCTAssertEqual(ArtistSongs.need(few, typed: "lantern song"), .artist)
        XCTAssertEqual(ArtistSongs.list(titled: theirs, with: few, typed: "lantern song", need: .artist).map(\.song.id), [1, 11, 12, 5])
    }

    /// Beats that are named after an artist.
    func testSongsNamedAfterAnArtistDontHideTheArtist() throws {
        let beats = try (1...5).map { try song($0, "Tin Fox (Type)", "Beats", 3) }
        let known = try (6...8).map { try song($0, "Song \($0)", "Tin Fox", 7) }
        let all = try known + [song(9, "Song 9", "Tin Fox", 7)]
        XCTAssertEqual(ArtistSongs.need(beats + known, typed: "tin fox"), .artist)
        XCTAssertEqual(ArtistSongs.list(all.reversed(), by: Artist(id: 7, name: "Tin Fox"), with: beats + known, typed: "tin fox").map(\.song.id),
                       [6, 7, 8, 9, 1, 2, 3, 4, 5], "in the order of the search, then the rest")
    }

    func testAnArtistsSongsAreTidied() throws {
        let songs = try [song(1, "Paper", "Ona", isClean: true), song(2, "Guest (feat. Ona)", "Band"), song(3, "Paper", "Ona"),
                         song(4, "PAPER", "Ona"), song(5, "Boats", "Band & Ona"), song(6, "Only Clean", "Ona", isClean: true)]
        XCTAssertEqual(ArtistSongs.tidied(songs, by: Artist(id: 7, name: "Ona")).map(\.song.id), [3, 5, 6, 2, 1])
    }

    func testTheTitleAmongAnArtistsSongs() throws {
        let songs = try [song(1, "Not Paper Boats", "Ona"), song(2, "Other", "Ona"), song(3, "Paper Boats", "Ona"), song(4, "Paperboats II", "Ona")]
        func found(_ rest: String...) -> [Int] { ArtistSongs.titled(rest, in: songs, by: Artist(id: 7, name: "Ona")).map(\.song.id) }
        XCTAssertEqual(found("paper", "boats"), [3, 1, 4])
        XCTAssertEqual(found("paper", "bo"), [3, 1, 4])
        XCTAssertEqual(found("papre", "boats"), [1, 3])
        XCTAssertEqual(found("lamps"), [])
    }
}
