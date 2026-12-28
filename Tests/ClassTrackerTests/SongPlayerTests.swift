import XCTest
import SwiftUI
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

/// One clip at a time, and every way it has to stop, with a made-up phone instead of its sound.
@MainActor
final class SongPlayerTests: XCTestCase {
    private var audio: FakeAudio!
    private var search: LinkSearch!
    private var sound: SongSound!
    private var player: SongPlayer!
    private var isInClass = false
    private var said: [ClipControl.Problem] = []

    override func setUp() async throws {
        let suite = "ct-tests-\(UUID().uuidString)"
        sound = SongSound(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        audio = FakeAudio()
        search = LinkSearch()
        player = makePlayer()
    }

    private func makePlayer(patience: Duration = .seconds(15)) -> SongPlayer {
        SongPlayer(audio: audio, search: { [unowned self] in self.search }, classIsOn: { [unowned self] in self.isInClass },
                   isVoiceOverOn: { false }, patience: patience)
    }

    private func control() -> ClipControl {
        let control = ClipControl(player: player, sound: sound)
        control.onProblem = { [unowned self] in said.append($0) }
        return control
    }

    private func song(_ id: Int, preview: String? = nil, start: Double = 0) throws -> PostSong {
        let link = preview ?? "https://audio-ssl.itunes.apple.com/\(id).m4a"
        let song = try XCTUnwrap(Song(id: id, title: "Song \(id)", artist: "Someone", link: "https://music.apple.com/us/album/x/\(id)", preview: link))
        return PostSong(song, start: start)
    }

    private func until(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ isTrue: () -> Bool) async {
        for _ in 0..<400 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isTrue(), what, file: file, line: line)
    }

    private func aMoment() async { try? await Task.sleep(for: .milliseconds(60)) }

    /// As Stories do for a photo.
    private func bringUp(_ control: ClipControl, _ song: PostSong, on photo: String, isAtRest: @escaping () -> Bool = { true }) -> Task<Void, Never> {
        let task = Task { await control.begin(Clip(song), .stories, on: photo, after: .milliseconds(10), isAtRest: isAtRest) }
        addTeardownBlock { task.cancel() }
        return task
    }

    // MARK: Playing

    func testOnlyTheChosenPartOverAndOver() async throws {
        let stories = control()
        _ = bringUp(stories, try song(1, start: 8), on: "a")
        await until("it starts by itself") { audio.isPlaying }
        XCTAssertEqual(audio.played.last?.range, 8...23)
        XCTAssertEqual(audio.played.last?.repeats, true)
        XCTAssertEqual(said, [])
    }

    func testOneClipInTheWholeApp() async throws {
        let home = control(), other = control()
        home.show(Clip(try song(1)), .byHand)
        home.tap()
        await until("the first plays") { audio.isPlaying }
        other.show(Clip(try song(2)), .byHand)
        other.tap()
        await until("the second plays") { audio.played.count == 2 }
        XCTAssertEqual(home.turn?.button, .play, "the first one's button knows")
        XCTAssertEqual(other.turn?.button, .pause)
        home.end()
        XCTAssertTrue(audio.isPlaying, "the first can't stop the second")
        other.end()
        XCTAssertFalse(audio.isPlaying)
        XCTAssertEqual(said, [])
    }

    func testPassingByMakesNoSound() async throws {
        let stories = control()
        var isAtRest = false
        let passing = bringUp(stories, try song(1), on: "a", isAtRest: { isAtRest })
        await aMoment()
        XCTAssertEqual(audio.played.count, 0, "still moving")
        passing.cancel()
        stories.end()
        isAtRest = true
        await aMoment()
        XCTAssertEqual(audio.played.count, 0)
        XCTAssertEqual(audio.loaded, [], "not even asked for")
    }

    func testCommentsPauseItAndItGoesOn() async throws {
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("it plays") { audio.isPlaying }
        audio.position = 6
        stories.hold(.covered, true)
        XCTAssertFalse(audio.isPlaying)
        stories.hold(.covered, false)
        await until("it goes on") { audio.isPlaying }
        XCTAssertEqual(audio.played.last?.position, 6)
        XCTAssertEqual(audio.loaded.count, 1, "not loaded again")
    }

    func testTheSoundIsRememberedForEveryPhoto() async throws {
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("it plays") { audio.isPlaying }
        stories.tap()
        XCTAssertFalse(audio.isPlaying)
        XCTAssertFalse(sound.isOn)
        XCTAssertEqual(stories.button(for: Clip(try song(2)), .stories, on: "b"), .soundOff)
        _ = bringUp(stories, try song(2), on: "b")
        await aMoment()
        XCTAssertFalse(audio.isPlaying)
    }

    // MARK: Making room

    func testNeverOverMyOwnMusic() async throws {
        audio.now.hasOtherAudio = true
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("the button is there") { stories.turn != nil }
        await aMoment()
        XCTAssertEqual(audio.played.count, 0)
        XCTAssertEqual(audio.loaded, [])
        XCTAssertEqual(stories.turn?.button, .play)
        XCTAssertEqual(said, [], "nobody asked")
        stories.tap()
        await until("it says why") { said == [.ownMusic] }
        XCTAssertEqual(audio.played.count, 0)
        XCTAssertEqual(stories.turn?.button, .play)
        audio.now.hasOtherAudio = false
        stories.tap()
        await until("paused, it plays") { audio.isPlaying }
    }

    func testMyMusicStartsWhileItLoads() async throws {
        audio.onLoad = { [unowned self] in audio.now.hasOtherAudio = true }
        let home = control()
        home.show(Clip(try song(1)), .byHand)
        home.tap()
        await until("it says why") { said == [.ownMusic] }
        XCTAssertEqual(audio.played.count, 0)
    }

    func testMyMusicStartsWhileItPlays() async throws {
        let home = control()
        home.show(Clip(try song(1)), .byHand)
        home.tap()
        await until("it plays") { audio.isPlaying }
        audio.onEvent?(.ownMusicStarted)
        XCTAssertFalse(audio.isPlaying)
        XCTAssertEqual(home.turn?.button, .play)
        XCTAssertEqual(said, [], "I know that I put it on")
    }

    func testInClassNothingStartsButATapDoes() async throws {
        isInClass = true
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("the button is there") { stories.turn != nil }
        await aMoment()
        XCTAssertEqual(audio.played.count, 0)
        stories.tap()
        await until("it plays") { audio.isPlaying }
        XCTAssertTrue(sound.isOn, "nothing is remembered")
    }

    func testHeadphonesPulledOut() async throws {
        for event in [ClipEvent.headphonesGone, .interrupted] {
            let stories = control()
            stories.opened()
            let first = bringUp(stories, try song(1), on: "a")
            await until("it plays") { audio.isPlaying }
            audio.onEvent?(event)
            XCTAssertFalse(audio.isPlaying)
            XCTAssertTrue(audio.stoppedAtOnce, "without fading out")
            first.cancel()
            let count = audio.played.count
            _ = bringUp(stories, try song(2), on: "b")
            await until("the next photo") { stories.owner == "b" }
            await aMoment()
            XCTAssertEqual(audio.played.count, count, "nor does the next photo's song, out loud")
            XCTAssertEqual(stories.turn?.button, .play)
            stories.end()
        }
        XCTAssertEqual(said, [])
    }

    func testHeadphonesTakenOffLongAgo() async throws {
        audio.now.hasHeadphones = true
        await player.lookAround()
        audio.now.hasHeadphones = false
        let stories = control()
        stories.opened()
        _ = bringUp(stories, try song(1), on: "a")
        await until("opened anew, it starts") { audio.isPlaying }
    }

    /// The halt is cleared when Stories open, not at the first photo that has a song.
    func testHeadphonesPulledOutOnAPhotoWithoutASong() async throws {
        let stories = control()
        await stories.inStories(isUp: false, photo: "a", song: nil)
        audio.onEvent?(.headphonesGone)
        await stories.inStories(isUp: true, photo: "a", song: nil)
        XCTAssertFalse(player.surroundings.isHalted, "opened: cleared, whatever the photo has")
        audio.onEvent?(.headphonesGone)
        let next = try song(1)
        let task = Task { await stories.inStories(isUp: true, photo: "b", song: next, after: .milliseconds(10)) }
        defer { task.cancel() }
        await until("the next photo") { stories.owner == "b" }
        await aMoment()
        XCTAssertEqual(audio.played.count, 0)
        XCTAssertEqual(stories.turn?.button, .play)
        stories.tap()
        await until("a tap plays it") { audio.isPlaying }
    }

    /// From here on nobody tells that the headphones went: the app finds out for itself.
    func testHeadphonesPulledOutWhileATappedSongLoads() async throws {
        isInClass = true
        for looksMeanwhile in [false, true] {
            audio.now.hasHeadphones = true
            audio.isHeld = true
            let home = control(), count = audio.loaded.count
            home.show(Clip(try song(looksMeanwhile ? 1 : 2)), .byHand)
            home.tap()
            await until("it loads") { audio.loaded.count == count + 1 }
            audio.now.hasHeadphones = false
            if looksMeanwhile { await player.lookAround() }
            audio.isHeld = false
            await until("it waits for a tap") { home.turn?.button == .play }
            await aMoment()
            XCTAssertEqual(audio.played.count, 0, "not out loud")
            home.end()
        }
        XCTAssertEqual(said, [], "I know that I pulled them out")
    }

    func testHeadphonesPulledOutJustBeforeItIsHeard() async throws {
        audio.now.hasHeadphones = true
        audio.beforeSound = { [unowned self] in audio.now.hasHeadphones = false }
        let home = control()
        home.show(Clip(try song(1)), .byHand)
        home.tap()
        await until("it waits for a tap") { home.turn?.button == .play }
        XCTAssertEqual(audio.played.count, 0)
        XCTAssertEqual(said, [])
        home.tap()
        await until("a tap plays it out loud") { audio.isPlaying }
    }

    func testHeadphonesPulledOutBeforeAnythingHasPlayed() async throws {
        audio.now.hasHeadphones = true
        let stories = control()
        await stories.inStories(isUp: true, photo: "a", song: nil)
        await until("it looks when they open") { audio.looks > 0 }
        await aMoment()
        audio.now.hasHeadphones = false
        let next = try song(1)
        let task = Task { await stories.inStories(isUp: true, photo: "b", song: next, after: .milliseconds(10)) }
        defer { task.cancel() }
        await until("the next photo") { stories.owner == "b" }
        await aMoment()
        XCTAssertEqual(audio.played.count, 0)
        XCTAssertEqual(stories.turn?.button, .play)
    }

    // MARK: Another app's sound that mixes

    func testItNeverStartsByItselfOverSoundThatMixesButATapDoes() async throws {
        audio.now.hasMixedAudio = true
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("the button is there") { stories.turn != nil }
        await aMoment()
        XCTAssertEqual(audio.loaded, [])
        XCTAssertEqual(stories.turn?.button, .play)
        stories.tap()
        await until("a tap plays it") { audio.isPlaying }
        XCTAssertEqual(said, [])
    }

    func testSoundThatMixesStartsWhileItLoads() async throws {
        audio.onLoad = { [unowned self] in audio.now.hasMixedAudio = true }
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("it waits for a tap") { stories.turn?.button == .play }
        XCTAssertEqual(audio.loaded.count, 1)
        XCTAssertEqual(audio.played.count, 0)
        XCTAssertEqual(said, [], "nobody asked")
    }

    /// The clip of the photo before still fades out.
    func testItWaitsUntilItCanTellWhoseSoundItIs() async throws {
        audio.now.hasMixedAudio = nil
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("the button is there") { stories.turn != nil }
        await aMoment()
        XCTAssertEqual(audio.played.count, 0)
        XCTAssertEqual(stories.turn?.button, .soundOn, "it's on its way")
        audio.now.hasMixedAudio = false
        await until("then it starts") { audio.isPlaying }
    }

    /// The sheet keeps one control for "Choose the part", however often that opens.
    func testHeadphonesPulledOutWhileChoosingAPart() async throws {
        audio.onEvent?(.headphonesGone)
        let part = control()
        part.opened()
        func choose(_ index: Int) -> Task<Void, Never> {
            let found = FakeSongSearch.catalogue[index]
            return Task { await part.begin(Clip(found, from: 0), .choosing, on: "part \(found.id)", after: .milliseconds(10)) }
        }
        let first = choose(0)
        await until("the sheet was opened anew: it starts") { audio.isPlaying }
        audio.onEvent?(.interrupted)
        first.cancel()
        part.end()
        part.opened()
        let second = choose(1)
        defer { second.cancel() }
        await until("the next song's part") { part.owner == "part 2" }
        await aMoment()
        XCTAssertEqual(audio.played.count, 1)
        XCTAssertEqual(part.turn?.button, .play)
    }

    // MARK: Leaving the app

    func testControlCenterOnlyPausesIt() async throws {
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("it plays") { audio.isPlaying }
        stories.hold(.away, true)
        XCTAssertFalse(audio.isPlaying)
        stories.hold(.away, false)
        await until("it goes on") { audio.isPlaying }
        XCTAssertEqual(stories.turn?.button, .soundOn)
    }

    func testBackFromTheBackgroundItWaitsForATap() async throws {
        let stories = control()
        stories.opened()
        let first = bringUp(stories, try song(1), on: "a")
        await until("it plays") { audio.isPlaying }
        stories.hold(.away, true)
        stories.leftApp()
        stories.hold(.away, false)
        await aMoment()
        XCTAssertFalse(audio.isPlaying)
        XCTAssertEqual(stories.turn?.button, .play)
        first.cancel()
        stories.opened()   // Comments closed, or the view appeared again
        _ = bringUp(stories, try song(2), on: "b")
        await until("the next photo") { stories.owner == "b" }
        await aMoment()
        XCTAssertEqual(audio.played.count, 1, "nor does the next one")
        stories.tap()
        await until("a tap plays it") { audio.isPlaying }
        XCTAssertTrue(sound.isOn, "nothing is remembered")
    }

    // MARK: Too late

    func testALoadThatEndsAfterThePhotoHasGone() async throws {
        audio.isHeld = true
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("it loads") { audio.loaded.count == 1 }
        stories.end()
        audio.isHeld = false
        await aMoment()
        XCTAssertEqual(audio.played.count, 0)
        XCTAssertNil(stories.turn)
        XCTAssertEqual(said, [])
    }

    /// "Use this part" at the moment the page asks what else plays: the page is still there, moving away.
    func testClosedBeforeItStarted() async throws {
        audio.isLookHeld = true
        let part = control()
        let found = FakeSongSearch.catalogue[0]
        let page = Task { await part.begin(Clip(found, from: 0), .choosing, on: "part 1", after: .milliseconds(10)) }
        defer { page.cancel() }
        await until("it asks") { audio.looks == 1 }
        part.end()
        audio.isLookHeld = false
        await aMoment()
        XCTAssertNil(part.turn)
        XCTAssertEqual(audio.loaded, [])
        XCTAssertEqual(audio.played.count, 0)
    }

    // MARK: What doesn't work

    func testAnOldLinkIsLookedUpOnce() async throws {
        let old = try song(1, preview: "https://audio-ssl.itunes.apple.com/old.m4a")
        audio.broken = ["old.m4a"]
        search.now[1] = "https://audio-ssl.itunes.apple.com/new.m4a"
        for _ in 0..<2 {
            let home = control()
            home.show(Clip(old), .byHand)
            home.tap()
            await until("the new link plays") { audio.isPlaying }
            home.end()
            // Another one between them, so that the first isn't still open.
            home.show(Clip(try song(2)), .byHand)
            home.tap()
            await until("another") { audio.isPlaying }
            home.end()
        }
        XCTAssertEqual(audio.loaded.filter { $0 == "old.m4a" }.count, 1)
        XCTAssertEqual(search.lookedUp, [1])
        XCTAssertEqual(said, [])
    }

    func testOneThatCannotPlayIsOnlySaidAfterATap() async throws {
        audio.broken = ["1.m4a"]
        let stories = control()
        _ = bringUp(stories, try song(1), on: "a")
        await until("a tap can try again") { stories.turn?.button == .play }
        XCTAssertEqual(said, [])
        stories.tap()
        await until("now it says so") { said == [.cannotPlay] }
        XCTAssertEqual(stories.turn?.button, .play)
        XCTAssertTrue(sound.isOn)
    }

    func testASlowNetworkGivesUp() async throws {
        player = makePlayer(patience: .milliseconds(50))
        audio.hangs = true
        let home = control()
        home.show(Clip(try song(1)), .byHand)
        home.tap()
        await until("it gives up") { said == [.cannotPlay] }
        XCTAssertEqual(home.turn?.button, .play)
    }

    func testAPreviewInTheSearchPlaysOnce() async throws {
        let found = try XCTUnwrap(FakeSongSearch.catalogue.first)
        let list = control()
        list.show(Clip(wholePreviewOf: found), .byHand)
        list.tap()
        await until("it plays") { audio.isPlaying }
        XCTAssertEqual(audio.played.last?.range, 0...30)
        XCTAssertEqual(audio.played.last?.repeats, false)
        audio.onEvent?(.finished)
        XCTAssertEqual(list.turn?.button, .play)
        XCTAssertEqual(said, [])
    }

    func testMovingThePart() async throws {
        let found = try XCTUnwrap(FakeSongSearch.catalogue.first)
        let page = control()
        page.show(Clip(found, from: 0), .choosing)
        let keeping = Task { await page.keepUp() }
        defer { keeping.cancel() }
        await until("it plays") { audio.isPlaying }
        page.hold(.sliding, true)
        XCTAssertFalse(audio.isPlaying, "silent under the finger")
        page.move(to: Clip(found, from: 3))
        page.move(to: Clip(found, from: 4))
        XCTAssertFalse(audio.isPlaying)
        page.hold(.sliding, false)
        await until("the new part") { audio.isPlaying }
        XCTAssertEqual(audio.played.last?.range, 4...19)
        XCTAssertNil(audio.played.last?.position, "from its beginning")
        page.tap()
        page.move(to: Clip(found, from: 9))
        await aMoment()
        XCTAssertFalse(audio.isPlaying, "paused, it stays silent")
        XCTAssertEqual(audio.loaded.count, 1)
    }

    /// One finger on the strip, another on Back, then the next song.
    func testLeavingThePartWithAFingerOnTheStrip() async throws {
        let first = FakeSongSearch.catalogue[0], second = FakeSongSearch.catalogue[1]
        let part = control()
        let page = Task { await part.begin(Clip(first, from: 0), .choosing, on: "part 1", after: .milliseconds(10)) }
        await until("it plays") { audio.isPlaying }
        part.hold(.sliding, true)
        part.end()
        page.cancel()
        let next = Task { await part.begin(Clip(second, from: 0), .choosing, on: "part 2", after: .milliseconds(10)) }
        defer { next.cancel() }
        await until("the next part plays") { audio.isPlaying }
        XCTAssertEqual(part.turn?.button, .pause)
        part.move(to: Clip(first, from: 5))
        XCTAssertEqual(part.clip, Clip(second, from: 0), "the finger is on the first song's strip")
        XCTAssertTrue(audio.isPlaying)
        XCTAssertEqual(audio.played.count, 2)
    }

    // MARK: The sheet

    func testANewSearchStopsThePreview() async throws {
        DataFlags.useFakeData = true   // no covers from the network
        defer { UserDefaults.standard.removeObject(forKey: DataFlags.useFakeDataKey) }
        let model = SongSearchModel(needsPreview: true, pause: .zero, search: { FakeSongSearch() })
        let preview = control()
        let sheet = SongSheet(model: model, previewClip: preview) { _ in }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: sheet.tendanceTheme().environment(\.scenePhase, .active))
        window.isHidden = false
        window.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: .milliseconds(300))   // it's up
        preview.show(Clip(wholePreviewOf: FakeSongSearch.catalogue[0]), .byHand)
        preview.tap()
        await until("the preview plays") { audio.isPlaying }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(audio.isPlaying, "nothing else stops it")
        model.text = "another"
        model.searchNow()
        await until("the new search stops it") { !audio.isPlaying }
        XCTAssertNil(preview.turn)
    }
}

@MainActor
private final class FakeAudio: ClipAudio {
    struct Played {
        var range: ClosedRange<TimeInterval>
        var position: TimeInterval?
        var repeats: Bool
    }

    var onEvent: ((ClipEvent) -> Void)?
    var position: TimeInterval?
    var now = AudioLook()
    /// File names whose loading fails.
    var broken: Set<String> = []
    var hangs = false
    /// Loading, or looking what else plays, waits, and doesn't hear that nobody wants it any more.
    var isHeld = false
    var isLookHeld = false
    private(set) var looks = 0
    var onLoad: () -> Void = {}
    /// It plays, but without a sound yet.
    var beforeSound: () -> Void = {}
    private(set) var loaded: [String] = []
    private(set) var played: [Played] = []
    private(set) var isPlaying = false
    private(set) var stoppedAtOnce = false

    func look() async -> AudioLook {
        looks += 1
        while isLookHeld { await Self.wait() }
        return now
    }

    private static func wait() async {
        await withCheckedContinuation { done in DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { done.resume() } }
    }

    func load(_ url: URL) async throws -> ClipFile {
        loaded.append(url.lastPathComponent)
        while isHeld { await Self.wait() }
        if hangs { try await Task.sleep(for: .seconds(60)) }
        if broken.contains(url.lastPathComponent) { throw URLError(.fileDoesNotExist) }
        onLoad()
        return ClipFile(length: 30)
    }

    func play(_ file: ClipFile, _ range: ClosedRange<TimeInterval>, at position: TimeInterval?, repeats: Bool,
              isAllowed: @MainActor () async -> Bool) async -> Bool {
        beforeSound()
        guard await isAllowed(), !Task.isCancelled else { return false }
        played.append(Played(range: range, position: position, repeats: repeats))
        isPlaying = true
        return true
    }

    func stop(atOnce: Bool) {
        isPlaying = false
        stoppedAtOnce = atOnce
    }
}

/// Preview links lead to themselves; `now`: what a song's link is today.
private final class LinkSearch: SongSearching, @unchecked Sendable {
    var now: [Int: String] = [:]
    private(set) var lookedUp: [Int] = []

    func search(_ text: String) async throws -> [Song] { [] }
    func song(id: Int) async throws -> Song? {
        lookedUp.append(id)
        return now[id].flatMap { Song(id: id, title: "Song", artist: "Someone", link: "https://music.apple.com/us/album/x/\(id)", preview: $0) }
    }
    func audioURL(for preview: URL) async throws -> URL { preview }
    func coverData(for artwork: URL) async throws -> Data { throw SongSearchError.unavailable }
}
