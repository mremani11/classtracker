import Foundation
import Observation

/// Photos that reached a Crew without their song, because its server refuses songs (the new Firestore rules aren't
/// pasted yet). The server answers after the post screen is closed, maybe after a relaunch, so it's kept here until
/// a screen has said it: "Posted to Lab Rats, without the song" (`PhotoPosting.doneWithoutSong` with the Crews'
/// names), then `said(_:)`.
@MainActor
@Observable
final class SongNotices {
    static let shared = SongNotices()
    static let key = "songs.leftOut.v1"

    /// One Crew's copy of a photo.
    struct Notice: Codable, Equatable {
        var photoID: String
        var crewID: String
        var takenAt: Date
    }

    /// One photo, with the Crews that got it without its song. Crews answer one by one, so it can grow.
    struct Post: Equatable, Identifiable {
        var takenAt: Date
        var crewIDs: [String]
        var id: Date { takenAt }
    }

    private(set) var waiting: [Notice]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        waiting = Self.saved(in: defaults)
    }

    /// What is still to be said, one entry per photo, the first to arrive first.
    var posts: [Post] {
        var out: [Post] = []
        for notice in waiting {
            if let i = out.firstIndex(where: { $0.takenAt == notice.takenAt }) {
                if !out[i].crewIDs.contains(notice.crewID) { out[i].crewIDs.append(notice.crewID) }
            } else {
                out.append(Post(takenAt: notice.takenAt, crewIDs: [notice.crewID]))
            }
        }
        return out
    }

    func add(_ notice: Notice) {
        readAgain()
        guard !waiting.contains(where: { $0.photoID == notice.photoID }) else { return }
        waiting.append(notice)
        save()
    }

    /// A screen said this. A Crew that answered since then is still to be said.
    func said(_ post: Post) {
        waiting.removeAll { $0.takenAt == post.takenAt && post.crewIDs.contains($0.crewID) }
        save()
    }

    /// The photo was deleted from the Crew, or (no `photoID`) I left the Crew: nothing to say any more.
    func forget(photoID: String? = nil, crewID: String) {
        readAgain()
        let left = waiting.filter { $0.crewID != crewID || (photoID != nil && $0.photoID != photoID) }
        guard left.count < waiting.count else { return }
        waiting = left
        save()
    }

    /// The app can start before the phone is first unlocked, when nothing saved can be read.
    private func readAgain() {
        let saved = Self.saved(in: defaults)
        let all = saved + waiting.filter { !saved.contains($0) }
        if all != waiting { waiting = all }
    }

    private func save() {
        if waiting.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else if let data = try? JSONEncoder().encode(waiting) {
            defaults.set(data, forKey: Self.key)
        }
    }

    private static func saved(in defaults: UserDefaults) -> [Notice] {
        SavedJSON.read([Notice].self, key: key, from: defaults) ?? []
    }
}
