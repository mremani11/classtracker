import XCTest
import SwiftUI
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

/// "Add a song": what the search does while I type, and pictures of every state of the song screens (kept with the
/// others, `rendered-screens`, to compare with docs/design/screens/16-song*.jpg).
@MainActor
final class SongScreensTests: XCTestCase {
    override func setUp() async throws { DataFlags.useFakeData = true }
    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: DataFlags.useFakeDataKey) }

    private func until(_ what: String, _ isTrue: () -> Bool) async {
        for _ in 0..<400 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isTrue(), what)
    }

    /// A search that has ended.
    private func model(_ text: String, failure: SongSearchError? = nil, needsPreview: Bool = true) async -> SongSearchModel {
        let model = SongSearchModel(needsPreview: needsPreview, pause: .zero, search: { FakeSongSearch(failure: failure) })
        model.text = text
        model.searchNow()
        await until("the search ends") { model.state != .searching }
        return model
    }

    // MARK: The search

    func testSearchesOnceWhenTypingPauses() async {
        let asked = CountingSearch()
        let model = SongSearchModel(pause: .milliseconds(80), search: { asked })
        for text in ["s", "so", "son", "song"] {
            model.text = text
            model.typed()
        }
        XCTAssertEqual(model.state, .searching)
        await until("results") { model.state != .searching }
        XCTAssertEqual(asked.texts, ["song"])
        model.text = "song "
        model.typed()
        guard case .results(_, areOld: false) = model.state else { return XCTFail("the same words: nothing to ask") }
        model.text = "songx"
        model.typed()
        guard case .results(_, areOld: true) = model.state else { return XCTFail("the earlier ones stay, at half strength") }
        await until("nothing found") { model.state == .nothing("songx") }
        model.text = "s"
        model.typed()
        XCTAssertEqual(model.state, .empty, "from two letters")
        XCTAssertEqual(asked.texts, ["song", "songx"])
    }

    func testTheSearchKeyDoesNotWait() async {
        let asked = CountingSearch()
        let model = SongSearchModel(pause: .seconds(30), search: { asked })
        model.text = "song"
        model.typed()
        model.searchNow()
        await until("results") { model.state != .searching }
        XCTAssertEqual(asked.texts, ["song"])
        let results = model.state
        model.searchNow()   // only to put the keyboard away
        XCTAssertEqual(model.state, results)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.state, results)
        XCTAssertEqual(asked.texts, ["song"], "that search had finished")
    }

    func testTheSearchKeyAfterNothingAndAfterAFailure() async {
        let songs = Array(FakeSongSearch.catalogue.filter { $0.previewLink != nil }.prefix(2))
        let busy = InTurnSearch([.failure(.tooManyRequests(retryIn: 30)), .success(FoundSongs(songs))])
        let model = SongSearchModel(pause: .zero, search: { busy })
        model.text = "ona do laporte"
        model.searchNow()
        await until("the failure") { model.state == .unavailable }
        model.searchNow()
        await until("the songs") { model.state == .results(songs, areOld: false) }

        let nothing = InTurnSearch([.success(FoundSongs([])), .success(FoundSongs(songs))])
        let other = SongSearchModel(pause: .zero, search: { nothing })
        other.text = "zzz"
        other.searchNow()
        await until("nothing") { other.state == .nothing("zzz") }
        other.searchNow()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(other.state, .nothing("zzz"), "it had looked everywhere")
    }

    /// Looking for the artist's songs was cut short: the Search key looks again, and the list stays where it is.
    func testTheSearchKeyAfterALookupCutShort() async {
        let songs = Array(FakeSongSearch.catalogue.filter { $0.previewLink != nil }.prefix(3))
        let service = InTurnSearch([.success(FoundSongs([songs[0]], isCutShort: true)), .failure(.offline),
                                    .success(FoundSongs([songs[1], songs[0], songs[2]])), .success(FoundSongs([]))])
        let model = SongSearchModel(pause: .zero, patience: .seconds(30), search: { service })
        model.text = "ona"
        model.searchNow()
        let first = SongSearchModel.State.results([songs[0]], areOld: false)
        await until("the first song") { model.state == first }

        model.searchNow()
        XCTAssertEqual(model.state, first, "not dimmed")
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.state, first, "a failure takes nothing away")

        model.searchNow()
        XCTAssertEqual(model.state, first)
        await until("more") { model.state != first }
        let all = SongSearchModel.State.results([songs[0], songs[1], songs[2]], areOld: false)
        XCTAssertEqual(model.state, all, "only under it")
        XCTAssertTrue(all.onlyAdds(to: first), "a preview plays on")

        model.searchNow()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.state, all)
        let left = await service.answers.count
        XCTAssertEqual(left, 1, "that one had finished")
    }

    /// Songs without a preview aren't shown, but there may be others.
    func testNoUsableSongsYetIsNotNoSongs() async throws {
        let song = try XCTUnwrap(FakeSongSearch.catalogue.first { $0.previewLink == nil })
        let service = InTurnSearch([.success(FoundSongs([song], isCutShort: true))])
        let model = SongSearchModel(needsPreview: true, pause: .zero, search: { service })
        model.text = "ona"
        model.searchNow()
        await until("the answer") { model.state != .searching }
        XCTAssertEqual(model.state, .unavailable)
    }

    func testTheSearchKeyAgainWhileItSearches() async {
        let asked = CountingSearch(answersAfter: ["song": 0.1])
        let model = SongSearchModel(pause: .zero, search: { asked })
        model.text = "song"
        model.searchNow()
        await until("asked") { asked.texts == ["song"] }
        model.searchNow()
        await until("results") { model.state != .searching }
        XCTAssertEqual(asked.texts, ["song"])
    }

    func testALateAnswerToAnOldSearch() async {
        let asked = CountingSearch(answersAfter: ["song": 0.15])
        let model = SongSearchModel(pause: .zero, search: { asked })
        model.text = "song"
        model.searchNow()
        await until("asked") { asked.texts == ["song"] }
        model.text = "papr lantrens"
        model.searchNow()
        await until("the new answer") { model.state == .nothing("papr lantrens") }
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(model.state, .nothing("papr lantrens"))
    }

    /// The artist's songs belong above the first ones, so those wait a moment for them.
    func testTheFirstSongsWaitShortlyForTheRest() async throws {
        let songs = FakeSongSearch.catalogue.filter { $0.previewLink != nil }
        let quick = SongSearchModel(pause: .zero, patience: .seconds(30), search: { TwoStepSearch(first: [songs[0]], all: [songs[1], songs[0]], after: .milliseconds(40)) })
        quick.text = "ona"
        quick.searchNow()
        await until("everything at once") { quick.state != .searching }
        XCTAssertEqual(quick.state, .results([songs[1], songs[0]], areOld: false))

        let slow = SongSearchModel(pause: .zero, patience: .zero, search: { TwoStepSearch(first: [songs[0]], all: [songs[1], songs[0]], after: .milliseconds(400)) })
        slow.text = "ona"
        slow.searchNow()
        await until("the first ones") { slow.state != .searching }
        let first = slow.state
        XCTAssertEqual(first, .results([songs[0]], areOld: false))
        await until("the rest") { slow.state != first }
        XCTAssertEqual(slow.state, .results([songs[0], songs[1]], areOld: false), "under them: nothing moves")
        XCTAssertTrue(slow.state.onlyAdds(to: first), "a preview plays on")
        XCTAssertFalse(first.onlyAdds(to: slow.state))
        XCTAssertFalse(first.onlyAdds(to: .searching))
        XCTAssertFalse(slow.state.onlyAdds(to: .results([songs[0]], areOld: true)), "of another search")
    }

    func testTypingOnWhileTheFirstSongsWait() async {
        let songs = FakeSongSearch.catalogue
        let model = SongSearchModel(pause: .zero, patience: .milliseconds(80), search: {
            TwoStepSearch(first: [songs[0]], all: [songs[0], songs[1]], after: .milliseconds(300))
        })
        model.text = "ona"
        model.searchNow()
        try? await Task.sleep(for: .milliseconds(30))
        model.text = "o"
        model.typed()
        try? await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(model.state, .empty)
    }

    func testTheWaitAfterTyping() {
        XCTAssertEqual(SongSearchModel.typingPause, .milliseconds(350))
    }

    /// Fake data is on here: a real song opens its page all the same.
    func testOnlyMadeUpSongsOpenNothing() throws {
        for song in FakeSongSearch.catalogue { XCTAssertNil(SongRow.page(of: PostSong(song)), song.title) }
        let real = try XCTUnwrap(PostSong(id: 1, title: "Front Row", artist: "The Early Birds",
                                          link: "https://music.apple.com/ca/album/x/1?i=2", preview: nil, start: 0, isExplicit: false))
        XCTAssertEqual(SongRow.page(of: real), real.link)
    }

    func testSongsWithoutAPreviewAreOnlyThereWithClipsOff() async {
        for (needsPreview, count) in [(true, 6), (false, 7)] {
            let model = await model("song", needsPreview: needsPreview)
            guard case .results(let songs, areOld: false) = model.state else { return XCTFail("\(model.state)") }
            XCTAssertEqual(songs.count, count)
            XCTAssertEqual(model.state.announcement, "\(count) songs found")
        }
    }

    func testWhatItSaysWhenThereIsNothing() async {
        let offline = await model("song", failure: .offline), busy = await model("song", failure: .tooManyRequests(retryIn: 9))
        XCTAssertEqual(offline.state, .offline)
        XCTAssertEqual(busy.state, .unavailable)
        XCTAssertTrue(offline.state.canTryAgain && busy.state.canTryAgain)
        XCTAssertEqual(offline.state.announcement, "You’re offline, so songs can’t be searched. You can post the photo without one.")
        let none = await model("papr lantrens")
        XCTAssertEqual(none.state.words(clipsAreOn: true)?.title, "No songs found for “papr lantrens”.")
        XCTAssertEqual(SongSearchModel.State.empty.words(clipsAreOn: false)?.title, "The song’s name shows on your photo.")
    }

    func testTheChosenPartIsPosted() throws {
        let song = try XCTUnwrap(FakeSongSearch.catalogue.first)
        let chosen = ChosenSong(song: song, part: PartChoice(start: 8))
        XCTAssertEqual(chosen.post.start, 8)
        XCTAssertEqual(chosen.post.id, song.id)
        XCTAssertEqual(chosen.post.spoken, "Front Row by The Early Birds")
        XCTAssertEqual(ChosenSong(song: FakeSongSearch.catalogue[1]).post.spoken, "Eight A.M. (Snooze Mix), explicit, by Paper Umbrella")
    }

    // MARK: Pictures

    func testTheSearchSheet() async throws {
        let results = await model("song"), none = await model("papr lantrens"), offline = await model("song", failure: .offline)
        let label = await model("song", needsPreview: false)
        let empty = SongSearchModel()
        for (name, model) in [("empty", empty), ("results", results), ("nothing-found", none), ("offline", offline), ("label-only", label)] {
            try await shoot("song-search-\(name)") { SongSheet(model: model) { _ in }.background(Theme.bar) }
        }
        try await shoot("song-search-results-large-text", light: false) {
            SongSheet(model: results) { _ in }.background(Theme.bar).environment(\.dynamicTypeSize, .accessibility3)
        }
        // What the keyboard leaves of the screen: Apple's line stays under the songs, never on them.
        let aboveKeyboard = CGSize(width: 402, height: 440)
        try await shoot("song-search-results-low", size: aboveKeyboard) { SongSheet(model: results) { _ in }.background(Theme.bar) }
        try await shoot("song-search-results-low-large-text", size: aboveKeyboard) {
            SongSheet(model: results) { _ in }.background(Theme.bar).environment(\.dynamicTypeSize, .accessibility3)
        }
    }

    func testChoosingThePart() async throws {
        let songs = FakeSongSearch.catalogue
        let chosen = ChosenSong(song: songs[0], part: PartChoice(start: 8))
        try await shoot("song-part") { SongSheet(chosen: chosen) { _ in }.background(Theme.bar) }
        try await shoot("song-part-short-preview", light: false) { SongSheet(chosen: ChosenSong(song: songs[3])) { _ in }.background(Theme.bar) }
        try await shoot("song-part-long-title", light: false) { SongSheet(chosen: ChosenSong(song: songs[5])) { _ in }.background(Theme.bar) }
        try await shoot("song-part-small-iphone", light: false, size: CGSize(width: 375, height: 620)) {
            SongSheet(chosen: chosen) { _ in }.background(Theme.bar)
        }
        try await shoot("song-part-large-text", light: false) {
            SongSheet(chosen: chosen) { _ in }.background(Theme.bar).environment(\.dynamicTypeSize, .accessibility3)
        }
    }

    func testTheRowOnAPhoto() async throws {
        let songs = FakeSongSearch.catalogue.map { PostSong($0) }
        let rows = VStack(spacing: 14) {
            SongRow(song: songs[0], button: .soundOn, tapSound: {})
            SongRow(song: songs[1], button: .soundOff, tapSound: {})
            SongRow(song: songs[5], button: .play, tapSound: {})
            SongRow(song: songs[6], button: .pause, tapSound: {})
            SongRow(song: songs[4], tapSound: {})
            PostSongPill(open: {}, remove: {})
            PostSongPill(song: ChosenSong(song: FakeSongSearch.catalogue[0]), open: {}, remove: {})
            PostSongPill(song: ChosenSong(song: FakeSongSearch.catalogue[5]), open: {}, remove: {})
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.1, green: 0.17, blue: 0.23))
        try await shoot("song-rows", light: false) { rows }
        try await shoot("song-rows-large-text", light: false, size: CGSize(width: 402, height: 1500)) {
            rows.environment(\.dynamicTypeSize, .accessibility3)
        }
    }

    /// Colours in a 40 × 40 reduction of the picture.
    private static func distinctColors(_ image: UIImage) -> Int {
        let side = 40
        var pixels = [UInt32](repeating: 0, count: side * side)
        guard let picture = image.cgImage,
              let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return 0 }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        return Set(pixels).count
    }

    private func shoot<Screen: View>(_ name: String, light: Bool = true, size: CGSize = CGSize(width: 402, height: 812),
                                     @ViewBuilder _ screen: () -> Screen) async throws {
        for style in [UIUserInterfaceStyle.dark, .light] where style == .dark || light {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = style
            window.rootViewController = UIHostingController(rootView: screen().tendanceTheme())
            window.isHidden = false
            window.layoutIfNeeded()
            try await Task.sleep(for: .seconds(1))   // covers come in
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            window.rootViewController = nil
            XCTAssertGreaterThan(Self.distinctColors(image), 4, "\(name) is blank")
            guard let folder = ProcessInfo.processInfo.environment["SHOTS_FOLDER"] else { continue }
            try image.jpegData(compressionQuality: 0.6)?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(style == .dark ? "dark" : "light").jpg"))
        }
    }
}

/// One answer after the other. The first ones of a search come early, too.
private actor InTurnSearch: SongSearching {
    private(set) var answers: [Result<FoundSongs, SongSearchError>]

    init(_ answers: [Result<FoundSongs, SongSearchError>]) { self.answers = answers }

    func search(_ text: String) async throws -> [Song] { try await search(text) { _ in }.songs }
    func search(_ text: String, early: @escaping @Sendable ([Song]) async -> Void) async throws -> FoundSongs {
        guard !answers.isEmpty else { throw SongSearchError.unavailable }
        let next = try answers.removeFirst().get()
        await early(Array(next.songs.prefix(1)))
        return next
    }
    func song(id: Int) async throws -> Song? { nil }
    func audioURL(for preview: URL) async throws -> URL { preview }
    func coverData(for artwork: URL) async throws -> Data { throw SongSearchError.unavailable }
}

/// Finds something at once, and everything a little later.
private struct TwoStepSearch: SongSearching {
    var first: [Song]
    var all: [Song]
    var after: Duration

    func search(_ text: String) async throws -> [Song] { all }
    func search(_ text: String, early: @escaping @Sendable ([Song]) async -> Void) async throws -> FoundSongs {
        await early(first)
        try await Task.sleep(for: after)
        return FoundSongs(all)
    }
    func song(id: Int) async throws -> Song? { nil }
    func audioURL(for preview: URL) async throws -> URL { preview }
    func coverData(for artwork: URL) async throws -> Data { throw SongSearchError.unavailable }
}

private final class CountingSearch: SongSearching, @unchecked Sendable {
    private(set) var texts: [String] = []
    /// In seconds, also when nobody waits any more.
    private let answersAfter: [String: Double]

    init(answersAfter: [String: Double] = [:]) { self.answersAfter = answersAfter }

    func search(_ text: String) async throws -> [Song] {
        texts.append(text)
        if let seconds = answersAfter[text] {
            await withCheckedContinuation { done in DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { done.resume() } }
        }
        return try await FakeSongSearch().search(text)
    }
    func song(id: Int) async throws -> Song? { nil }
    func audioURL(for preview: URL) async throws -> URL { preview }
    func coverData(for artwork: URL) async throws -> Data { throw SongSearchError.unavailable }
}
