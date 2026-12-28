import XCTest
@testable import ClassDomain

/// The song on a photo post: which part plays, what text and links are taken, and that a bad one never costs the post.
final class SongTests: XCTestCase {
    private let page = "https://music.apple.com/us/album/made-up/1?i=2&uo=4"
    private let preview = "https://audio-ssl.itunes.apple.com/itunes-assets/a/mzaf_1.plus.aac.p.m4a"

    private func stored(id: Int = 7, title: String = "Front Row", artist: String = "The Early Birds", link: String? = nil,
                        preview: String? = "https://audio-ssl.itunes.apple.com/a.m4a", start: Double = 5) -> PostSong? {
        PostSong(id: id, title: title, artist: artist, link: link ?? page, preview: preview, start: start, isExplicit: true)
    }

    // MARK: The part that plays

    func testAClipIsAtMost15SecondsAndInsideThePreview() {
        XCTAssertEqual(SongClip.range(start: 0, previewLength: 30), 0...15)
        XCTAssertEqual(SongClip.range(start: 15, previewLength: 30.001), 15...30)
        XCTAssertEqual(SongClip.range(start: 28, previewLength: 30), 15...30, "moved back, never shorter than it can be")
        XCTAssertEqual(SongClip.range(start: 10, previewLength: 20), 5...20)
        XCTAssertEqual(SongClip.range(start: 10, previewLength: 9), 0...9, "all of a short preview")
        XCTAssertEqual(SongClip.range(start: 3, previewLength: 0), 0...0)
        XCTAssertEqual(SongClip.range(start: -4, previewLength: 90), 0...15)
        for length in [Double.nan, .infinity] { XCTAssertEqual(SongClip.range(start: 6, previewLength: length), 6...21) }
        for start in [Double.nan, .infinity, -.infinity] { XCTAssertEqual(SongClip.range(start: start, previewLength: 30), 0...15) }
        for length in stride(from: 0.0, through: 40, by: 0.7) {
            for start in stride(from: -2.0, through: 40, by: 0.33) {
                let part = SongClip.range(start: start, previewLength: length)
                XCTAssertGreaterThanOrEqual(part.lowerBound, 0)
                XCTAssertLessThanOrEqual(part.upperBound, length)
                XCTAssertLessThanOrEqual(part.upperBound - part.lowerBound, SongClip.maxLength + 1e-9)
            }
        }
        XCTAssertEqual(SongClip.latestStart(previewLength: 20), 5)
        XCTAssertEqual(SongClip.latestStart(previewLength: 9), 0)
    }

    func testPickingASongKeepsTheStartInside() throws {
        let song = try XCTUnwrap(Song(id: 1, title: "A", artist: "B", link: page, preview: preview, isExplicit: true))
        XCTAssertEqual(PostSong(song, start: 12, previewLength: 20).start, 5)
        XCTAssertEqual(PostSong(song, start: 99).start, SongClip.latestStart)
        XCTAssertTrue(PostSong(song).isExplicit)
        let silent = try XCTUnwrap(Song(id: 1, title: "A", artist: "B", link: page))
        XCTAssertEqual(PostSong(silent, start: 9).start, 0)
        XCTAssertNil(PostSong(silent).previewToPlay)
    }

    func testTurningClipsOffKeepsTheLabelAndTheLink() throws {
        let link = URL(string: preview)
        XCTAssertEqual(SongPlayback.toPlay(link, isOn: true), link)
        XCTAssertNil(SongPlayback.toPlay(link, isOn: false))
        let song = try XCTUnwrap(stored())
        XCTAssertEqual(song.previewToPlay != nil, SongPlayback.isOn)
        XCTAssertEqual(song.link.absoluteString, page)
    }

    // MARK: Links

    func testOnlyApplesOwnLinksAreTaken() {
        for good in [page, "https://itunes.apple.com/us/album/1"] { XCTAssertEqual(AppleLinks.page(good)?.absoluteString, good) }
        XCTAssertEqual(AppleLinks.preview(preview)?.absoluteString, preview)
        XCTAssertNotNil(AppleLinks.artwork("https://is1-ssl.mzstatic.com/image/thumb/a/300x300bb.jpg"))
        let bad: [String?] = [
            nil, "", "music.apple.com/a", "http://music.apple.com/a", "HTTPS://music.apple.com/a", "https://music.apple.com",
            "https://music.apple.com/", "https://evil.com/a", "https://music.apple.com.evil.com/a", "https://evilmusic.apple.com/a",
            "https://music.apple.com@evil.com/a", "https://evil.com/https://music.apple.com/a", "https://music.apple.com:99/a",
            "https://music.apple.com\\@evil.com/a", "https://evil.com#music.apple.com/a", "https://evil.com?.itunes.apple.com/a",
            "https://music.apple.com/a b", "https://music.apple.com/a\nb", "https://music.apple.com/é", "javascript:alert(1)",
            "https://music.apple.com/" + String(repeating: "a", count: AppleLinks.maxLength),
            "https://audio.evil.com/.itunes.apple.com/a", "https://audio-ssl.itunes.apple.com@evil.com/a",
            "https://audio.x.itunes.apple.com/a", "https://click.itunes.apple.com/a", "https://mzstatic.com.evil.com/a",
        ]
        for text in bad {
            XCTAssertNil(AppleLinks.page(text), text ?? "nil")
            XCTAssertNil(AppleLinks.preview(text), text ?? "nil")
            XCTAssertNil(AppleLinks.artwork(text), text ?? "nil")
        }
        XCTAssertNil(AppleLinks.preview(page))
        XCTAssertNil(AppleLinks.page(preview))
    }

    func testACoverComesInTheSizeAskedFor() throws {
        let link = "https://is1-ssl.mzstatic.com/image/thumb/a/100x100bb.jpg"
        XCTAssertEqual(AppleLinks.artwork(link, pixels: 150)?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/a/150x150bb.jpg")
        XCTAssertEqual(AppleLinks.artwork(link)?.absoluteString, link)
        for other in ["100x100bb.jpg/cover.png", "a.jpg", "a/9999x9999bb.png?x=/100x100bb.jpg", "a/9999x9999bb.png#/100x100bb.jpg"] {
            for pixels in [nil, 150] {
                XCTAssertNil(AppleLinks.artwork("https://is1-ssl.mzstatic.com/\(other)", pixels: pixels), "no size at the end: \(other)")
            }
        }
        for bad in ["https://.mzstatic.com/a", "https://a.b.mzstatic.com/a", "https://mzstatic.com/a", "https://evilmzstatic.com/a"] {
            XCTAssertNil(AppleLinks.artwork(bad, pixels: 150), bad)
        }
        let song = try XCTUnwrap(Song(id: 1, title: "A", artist: "B", link: page, artwork: link))
        XCTAssertEqual(song.largeArtwork?.lastPathComponent, "450x450bb.jpg")
        XCTAssertEqual(PostSong(song).artwork?.lastPathComponent, "150x150bb.jpg")
        XCTAssertEqual(Song(id: 1, title: "A", artist: "B", link: page, artwork: "https://evil.com/a.jpg")?.artwork, nil)
    }

    func testABadCoverOnlyCostsTheCover() throws {
        let cover = "https://is1-ssl.mzstatic.com/a/150x150bb.jpg"
        let song = try XCTUnwrap(PostSong(id: 7, title: "A", artist: "B", link: page, preview: nil, artwork: cover, start: 0, isExplicit: false))
        XCTAssertEqual(song.artwork?.absoluteString, cover)
        let data = try JSONEncoder().encode(song)
        XCTAssertEqual(try JSONDecoder().decode(PostSong.self, from: data), song)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["artwork"] = "https://is1-ssl.mzstatic.com/a/20000x20000bb.png"
        let huge = try JSONDecoder().decode(PostSong.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertEqual(huge.artwork?.absoluteString, "https://is1-ssl.mzstatic.com/a/150x150bb.png", "a changed post can't choose the size")
        for bad in ["https://evil.com/a.jpg", "https://is1-ssl.mzstatic.com/a.jpg", "", 5] as [Any] {
            fields["artwork"] = bad
            let read = try JSONDecoder().decode(PostSong.self, from: JSONSerialization.data(withJSONObject: fields))
            XCTAssertNil(read.artwork)
            XCTAssertEqual(read.title, "A")
        }
    }

    func testTheWordsWhenTheSongDidntGo() {
        XCTAssertEqual(PhotoPosting.doneWithoutSong(["Lab Rats"]), "Posted to Lab Rats, without the song")
        XCTAssertEqual(PhotoPosting.doneWithoutSong(["A", "B", "C"]), "Posted to 3 Crews, without the song")
    }

    // MARK: What's stored

    func testASongThatBreaksARuleIsNoSong() {
        XCTAssertNotNil(stored())
        XCTAssertNotNil(stored(preview: nil))
        XCTAssertNil(stored(id: 0))
        XCTAssertNil(stored(title: " \n "))
        XCTAssertNil(stored(artist: ""))
        XCTAssertNil(stored(link: "https://evil.com/a"))
        XCTAssertNil(stored(preview: "https://evil.com/a.m4a"))
        for start in [-0.1, 15.1, .nan, .infinity] { XCTAssertNil(stored(start: start)) }
    }

    func testTextIsOneShortLine() {
        XCTAssertEqual(SongText.clean("  Front\n Row\t"), "Front Row")
        XCTAssertEqual(SongText.clean("a\u{202E}b\u{0}c"), "abc")
        XCTAssertEqual(SongText.clean("👩‍👩‍👧 family"), "👩‍👩‍👧 family")
        let long = SongText.clean(String(repeating: "x", count: 500))
        XCTAssertEqual(long.count, SongText.maxCharacters)
        XCTAssertTrue(long.hasSuffix("…"))
        for raw in [String(repeating: "👩‍👩‍👧", count: 90), String(repeating: "x", count: 500), String(repeating: "é ", count: 90)] {
            let text = SongText.clean(raw)
            XCTAssertLessThanOrEqual(text.utf8.count, SongText.maxBytes, "what the server's rules take")
            XCTAssertLessThanOrEqual(text.count, SongText.maxCharacters)
            XCTAssertFalse(text.isEmpty)
            XCTAssertEqual(SongText.clean(text), text, "reading it back changes nothing")
        }
    }

    func testAPostKeepsItsSongAndSurvivesABadOne() throws {
        let post = FeedItem(id: "photo:p", memberID: "a", createdAt: Date(timeIntervalSince1970: 1_797_523_200),
                            kind: .photo(photoID: "p", sessionID: nil), song: stored())
        let data = try JSONEncoder().encode(post)
        XCTAssertEqual(try JSONDecoder().decode(FeedItem.self, from: data), post)

        var plain = post
        plain.song = nil
        let old = try JSONEncoder().encode(plain)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("song"), "same shape as before")
        XCTAssertEqual(try JSONDecoder().decode(FeedItem.self, from: old), plain)

        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let evil: [String: Any] = ["id": 7, "title": "A", "artist": "B", "link": "https://evil.com/a", "start": 0]
        for bad in ["a song", 5, ["id": 7], evil] as [Any] {
            fields["song"] = bad
            XCTAssertEqual(try JSONDecoder().decode(FeedItem.self, from: JSONSerialization.data(withJSONObject: fields)), plain)
        }
    }
}
