import Foundation
import Observation
import ClassDomain
import ClassSync

/// "Add a song": searches while I type, and what the list shows.
@MainActor
@Observable
final class SongSearchModel {
    enum State: Equatable {
        case empty
        /// Only the first time; after that the earlier results stay.
        case searching
        /// `areOld`: a new search is on its way.
        case results([Song], areOld: Bool)
        case nothing(String)
        case offline
        case unavailable
    }

    private(set) var state = State.empty
    var text = ""

    @ObservationIgnored private var asked = ""
    /// The search is under way, not waiting for a pause in typing.
    @ObservationIgnored private var isSent = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let search: @MainActor () -> any SongSearching
    @ObservationIgnored private let pause: Duration
    /// Clips are switched on, so a song without a preview is no use.
    let needsPreview: Bool

    static let fewestLetters = 2
    /// Typing has paused when no letter came for this long.
    nonisolated static let typingPause = Duration.milliseconds(350)

    init(needsPreview: Bool = SongPlayback.isOn, pause: Duration = SongSearchModel.typingPause,
         search: @escaping @MainActor () -> any SongSearching = { SongSearch.current }) {
        self.needsPreview = needsPreview
        self.pause = pause
        self.search = search
    }

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Something was typed: searches once typing pauses.
    func typed() {
        guard words != asked else { return }
        ask(after: pause)
    }

    /// The Search key: at once.
    func searchNow() {
        if words == asked {
            if isSent { return }
            switch state {
            case .results(_, areOld: false), .nothing: return
            default: break
            }
        }
        ask(after: nil)
    }

    func tryAgain() { ask(after: nil) }

    private func ask(after pause: Duration?) {
        work?.cancel()
        isSent = false
        let words = self.words
        asked = words
        guard words.count >= Self.fewestLetters else {
            state = .empty
            return
        }
        if case .results(let songs, _) = state { state = .results(songs, areOld: true) } else { state = .searching }
        work = Task {
            if let pause { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            isSent = true
            let next = await answer(to: words)
            // Typing went on: another search has taken over.
            guard !Task.isCancelled else { return }
            isSent = false
            if let next { state = next }
        }
    }

    /// Nil: typing went on.
    private func answer(to words: String) async -> State? {
        do {
            let songs = try await search().search(words).filter { !needsPreview || $0.previewLink != nil }
            return songs.isEmpty ? .nothing(words) : .results(songs, areOld: false)
        } catch SongSearchError.offline {
            return .offline
        } catch is CancellationError {
            return nil
        } catch {
            return .unavailable
        }
    }
}

extension SongSearchModel.State {
    /// In place of a list. Nil: there is one, or it's still searching.
    func words(clipsAreOn: Bool) -> (title: String, sub: String?)? {
        let without = "You can post the photo without one."
        switch self {
        case .searching, .results: return nil
        case .empty: return (clipsAreOn ? "The part you choose plays on your photo." : "The song’s name shows on your photo.", nil)
        case .nothing(let text): return ("No songs found for “\(text)”.", "Check the spelling, or try the artist.")
        case .offline: return ("You’re offline, so songs can’t be searched.", without)
        case .unavailable: return ("Songs can’t be searched right now.", without)
        }
    }

    var canTryAgain: Bool { self == .offline || self == .unavailable }

    /// What VoiceOver says when a search has ended.
    var announcement: String? {
        switch self {
        case .empty, .searching, .results(_, areOld: true): return nil
        case .results(let songs, _): return songs.count == 1 ? "1 song found" : "\(songs.count) songs found"
        case .nothing, .offline, .unavailable:
            return words(clipsAreOn: true).map { [$0.title, $0.sub].compactMap { $0 }.joined(separator: " ") }
        }
    }
}

/// The song picked for a photo that isn't posted yet.
struct ChosenSong: Equatable {
    var song: Song
    var part = PartChoice()

    var post: PostSong { PostSong(song, start: TimeInterval(part.start), previewLength: part.length) }
}
