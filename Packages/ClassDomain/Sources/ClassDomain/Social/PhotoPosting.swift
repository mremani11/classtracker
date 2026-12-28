import Foundation

/// Posting a class photo after the camera is closed, from Me: until when, to which Crews, and the words for it.
///
/// **Until when:** the week it was taken in, Monday to Sunday, like the feed. After that the Crews' photos of that
/// week are gone and its recap is made, and a photo that came in later would change it.
///
/// Nothing about the score depends on it: the photo counted the class when it was taken. The post carries the time
/// the photo was taken, so it takes its old place in the feed and never looks newer than it is.
public enum PhotoPosting {
    public static func isOpen(takenAt: Date, at now: Date, calendar: Calendar) -> Bool {
        Scoring.weekInterval(containing: now, calendar: calendar).start <= takenAt
            && takenAt < Scoring.weekInterval(containing: now, calendar: calendar).end
    }

    /// The Crews whose feed has this photo of mine: known by who took it and when, as in Stories (`StoryPhoto.id`),
    /// so also when this phone's archive doesn't know that it was posted.
    public static func crewsShowing(takenAt: Date, by memberID: String, posts: [String: [FeedItem]]) -> Set<String> {
        let id = StoryPhoto.id(memberID: memberID, takenAt: takenAt)
        return Set(posts.filter { crew in
            crew.value.contains { StoryPhoto(crewID: crew.key, item: $0)?.id == id }
        }.keys)
    }

    /// The Crews that can still get it, in their order. Empty: there is nothing to offer.
    public static func crewsWithout(crewIDs: [String], having: Set<String>, takenAt: Date, at now: Date,
                                    calendar: Calendar) -> [String] {
        isOpen(takenAt: takenAt, at: now, calendar: calendar) ? crewIDs.filter { !having.contains($0) } : []
    }

    // MARK: Words

    /// The button on the photo. `missing`: the names of the Crews that don't have it.
    public static func button(missing: [String]) -> String {
        missing.count == 1 ? "Post to \(missing[0])" : "Post to Crews"
    }

    /// "Posted to Lab Rats". More than two Crews aren't named one by one.
    public static func done(_ crews: [String]) -> String {
        crews.count > 2 ? "Posted to \(crews.count) Crews" : "Posted to \(CancellationPosting.list(crews))"
    }

    /// The server took the photo but refused its song (`SongNotices` in the app).
    public static func doneWithoutSong(_ crews: [String]) -> String { done(crews) + ", without the song" }

    public static let tooLate = "This photo is from an earlier week, so it can’t be posted any more."
    /// Right after the camera is closed with a photo no Crew has.
    public static let hint = "Saved, not posted. You can still post it from Me."
}
