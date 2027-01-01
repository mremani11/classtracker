import XCTest
import ClassDomain
@testable import ClassTracker

/// When a song may play and what its button shows (docs/design/songs.md, "The sound button").
@MainActor
final class ClipTurnTests: XCTestCase {
    private let quiet = ClipSurroundings()
    private let inTheWay: [String: ClipSurroundings] = [
        "own music": .init(ownMusic: true), "sound that mixes": .init(otherSound: true), "a class": .init(classIsOn: true), "VoiceOver": .init(voiceOver: true),
        "headphones out, or back from the background": .init(isHalted: true),
    ]

    private func turn(_ place: ClipTurn.Place, hasClip: Bool = true, _ around: ClipSurroundings = .init(), isSoundOn: Bool = true) -> ClipTurn {
        ClipTurn(place, hasClip: hasClip, surroundings: around, isSoundOn: isSoundOn)
    }

    func testInStoriesItStartsByItselfAndTheButtonIsTheSound() {
        var song = turn(.stories)
        XCTAssertTrue(song.wantsSound)
        XCTAssertEqual(song.button, .soundOn)
        XCTAssertEqual(song.tap(), false, "remembered for every photo")
        XCTAssertFalse(song.wantsSound)
        XCTAssertEqual(song.button, .soundOff)
        XCTAssertEqual(song.tap(), true)
        XCTAssertTrue(song.wantsSound)

        let off = turn(.stories, isSoundOn: false)
        XCTAssertFalse(off.wantsSound)
        XCTAssertEqual(off.button, .soundOff)
    }

    func testNothingStartsByItselfWhenItWouldBeInTheWay() {
        for (what, around) in inTheWay {
            for place in [ClipTurn.Place.stories, .choosing] {
                for isSoundOn in [true, false] {
                    var song = turn(place, around, isSoundOn: isSoundOn)
                    XCTAssertFalse(song.wantsSound, what)
                    XCTAssertEqual(song.button, .play, "\(what): wins over the speaker, on or off")
                    XCTAssertNil(song.tap(), "\(what): nothing is remembered")
                    XCTAssertEqual(song.button, .pause, what)
                }
            }
        }
    }

    func testOnHomeAndInTheSearchOnlyATapPlays() {
        for isSoundOn in [true, false] {
            var song = turn(.byHand, isSoundOn: isSoundOn)
            XCTAssertFalse(song.wantsSound)
            XCTAssertEqual(song.button, .play)
            XCTAssertNil(song.tap())
            XCTAssertTrue(song.wantsSound)
            XCTAssertNil(song.tap())
            XCTAssertEqual(song.button, .play)
        }
    }

    func testChoosingThePartDoesNotMindTheSoundOfStories() {
        XCTAssertEqual(turn(.choosing, isSoundOn: false).button, .pause)
        XCTAssertTrue(turn(.choosing, isSoundOn: false).wantsSound)
    }

    func testWithoutAClipThereIsNoButton() {
        for place in [ClipTurn.Place.stories, .choosing, .byHand] {
            var song = turn(place, hasClip: false)
            XCTAssertNil(song.button)
            XCTAssertNil(song.tap())
            XCTAssertFalse(song.wantsSound)
        }
    }

    func testWhatComesAlongStopsASongThatStartedByItselfForGood() {
        for (what, around) in inTheWay {
            var song = turn(.stories)
            song.changed(around)
            XCTAssertEqual(song.button, .play, what)
            song.changed(quiet)
            XCTAssertFalse(song.wantsSound, "\(what) is over: still only a tap plays it")
        }
        var off = turn(.stories, isSoundOn: false)
        off.changed(.init(classIsOn: true))
        XCTAssertEqual(off.button, .play)
    }

    func testASongITappedGoesOnInClassButNeverOverMyMusic() {
        let cases: [(ClipSurroundings, Bool)] = [(.init(classIsOn: true), true), (.init(voiceOver: true), true),
                                                 (.init(otherSound: true), true),
                                                 (.init(ownMusic: true), false), (.init(isHalted: true), false)]
        for (around, goesOn) in cases {
            var song = turn(.byHand)
            _ = song.tap()
            song.changed(around)
            XCTAssertEqual(song.wantsSound, goesOn, "\(around)")
        }
    }

    func testLeavingTheApp() {
        var stories = turn(.stories), off = turn(.stories, isSoundOn: false), home = turn(.byHand)
        _ = home.tap()
        for left in [ClipSurroundings(isHalted: true), quiet] {
            stories.changed(left)
            off.changed(left)
            home.changed(left)
            for song in [stories, off, home] {
                XCTAssertFalse(song.wantsSound)
                XCTAssertEqual(song.button, .play, "waits for a tap")
            }
        }
    }

    func testATimetableThatCannotBeReadMayHaveAClassOn() {
        XCTAssertTrue(SongPlayer.mayBeInClass(schedule: nil, now: .now, calendar: .current))
        XCTAssertFalse(SongPlayer.mayBeInClass(schedule: Schedule(), now: .now, calendar: .current), "no classes at all")
    }

    func testABrokenSavedTimetableMayHaveAClassOn() throws {
        let suite = "ct-tests-\(UUID().uuidString)"
        let saved = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        XCTAssertEqual(SongPlayer.savedSchedule(in: saved)?.meetings.count, 0, "nothing saved: no classes")
        for broken in [Data("{ broken".utf8) as Any, "not even data"] {
            saved.set(broken, forKey: "schedule.v1")
            let schedule = SongPlayer.savedSchedule(in: saved)
            XCTAssertNil(schedule)
            XCTAssertTrue(SongPlayer.mayBeInClass(schedule: schedule, now: .now, calendar: .current))
        }
    }

    func testOneThatCannotPlayWaitsForATap() {
        var song = turn(.stories)
        song.stop()
        XCTAssertEqual(song.button, .play)
        _ = song.tap()
        XCTAssertTrue(song.wantsSound)
    }

    // MARK: The part

    func testThePartStaysInsideThePreview() {
        var part = PartChoice()
        XCTAssertEqual([part.start, part.end, part.lastStart], [0, 15, 15])
        XCTAssertEqual(part.words, "0:00 to 0:15")
        part.move(to: 8)
        XCTAssertEqual(part.words, "0:08 to 0:23")
        XCTAssertEqual(part.spoken, "second 8 to second 23 of 30")
        part.move(to: 40)
        XCTAssertEqual(part.start, 15)
        part.move(to: -3)
        XCTAssertEqual(part.start, 0)
    }

    /// How VoiceOver moves it: there are no buttons for it.
    func testVoiceOverMovesItASecondAtATime() {
        var part = PartChoice(start: 14)
        var spoken: [String] = []
        for later in [true, true, false, false] {
            part.step(later: later)
            spoken.append(part.spoken)
        }
        XCTAssertEqual(spoken, ["second 15 to second 30 of 30", "second 15 to second 30 of 30",
                                "second 14 to second 29 of 30", "second 13 to second 28 of 30"])
        part.move(to: 0)
        part.step(later: false)
        XCTAssertEqual(part.start, 0)
    }

    func testSlidingGoesInWholeSeconds() {
        let part = PartChoice(start: 5)
        XCTAssertEqual(part.slid(from: 5, by: 0, width: 300), 5)
        XCTAssertEqual(part.slid(from: 5, by: 31, width: 300), 8)
        XCTAssertEqual(part.slid(from: 5, by: -14, width: 300), 4)
        XCTAssertEqual(part.slid(from: 5, by: 900, width: 300), 15)
        XCTAssertEqual(part.slid(from: 5, by: -900, width: 300), 0)
        XCTAssertEqual(part.slid(from: 5, by: 10, width: 0), 5)
    }

    func testAShortPreview() {
        var part = PartChoice(start: 12)
        part.measured(.nan)
        part.measured(0)
        XCTAssertEqual(part.start, 12, "not a length")
        part.measured(20.04)
        XCTAssertEqual([part.start, part.end], [5, 20])
        part.measured(12)
        XCTAssertFalse(part.canMove, "all of it plays")
        XCTAssertEqual([part.start, part.end], [0, 12])
    }
}
