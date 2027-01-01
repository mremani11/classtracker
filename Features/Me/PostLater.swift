import SwiftUI
import ClassDomain
import ClassSync

/// Posting a photo after the camera is closed, from the photo itself in Me. The rules are `PhotoPosting`
/// (tested); this reads the stores for it.
///
/// - Until the end of the week it was taken in, to the Crews that don't have it. Without a Crew there is nothing
///   to offer; it comes once I'm in one.
/// - Also a photo I deleted from my Crews: it's a new post then, without the old comments and reactions.
/// - Offline it works like posting from the camera: the phone keeps the post and sends it later. From then on
///   the Crew counts as having it, unless its server refuses it for good.
@MainActor
enum PostLater {
    private static var social: SocialModel { SocialModel.shared }

    /// Photos on their way to a Crew right now. That goes on when the screen is closed (another class's reminder).
    static var sending: Set<String> = []

    /// The Crews I'm in that have it, or will: as far as my archive knows, the Crews' feeds show, and posts are still
    /// waiting for the server. Each of them alone can miss one (the app was closed right after posting, the list
    /// couldn't be written, the Crew hasn't loaded).
    static func crewsHaving(_ record: PhotoRecord) -> Set<String> {
        crewsHaving(record, legacyGroupID: SyncProvider.shared.legacyGroupID, me: CrewScreens.myID,
                    posts: social.crewSnapshots.mapValues(\.posts))
            .union(SyncProvider.shared.crewsAwaitingPhoto(takenAt: record.takenAt))
            .intersection(social.crewChoices.map(\.groupID))
    }

    static func crewsHaving(_ record: PhotoRecord, legacyGroupID: String?, me: String?, posts: [String: [FeedItem]]) -> Set<String> {
        let known = Set(CrewPhotoSharing.copies(of: record, legacyGroupID: legacyGroupID).keys)
        guard let me else { return known }
        return known.union(PhotoPosting.crewsShowing(takenAt: record.takenAt, by: me, posts: posts))
    }

    /// The Crews it can still go to, in their order.
    static func crewsWithout(_ record: PhotoRecord, now: Date = .now) -> [CrewMembership] {
        let crews = social.crewChoices
        guard !crews.isEmpty, !social.staysHere(record.occurrenceID) else { return [] }
        let ids = PhotoPosting.crewsWithout(crewIDs: crews.map(\.groupID), having: crewsHaving(record), takenAt: record.takenAt,
                                            at: now, calendar: social.calendar)
        return crews.filter { ids.contains($0.groupID) }
    }

    /// Why it can't go to these Crews now. A Crew that hasn't loaded may have it already, so it has to wait.
    static func problem(_ record: PhotoRecord, to crewIDs: [String], now: Date = .now) -> String? {
        if sending.contains(record.id) { return "It’s being posted right now. Try again in a moment." }
        guard PhotoPosting.isOpen(takenAt: record.takenAt, at: now, calendar: social.calendar) else { return PhotoPosting.tooLate }
        let waiting = social.crewChoices.filter { crewIDs.contains($0.groupID) && social.crewSnapshots[$0.groupID] == nil }
        return waiting.isEmpty ? nil : "\(CancellationPosting.list(waiting.map(\.groupName))) \(waiting.count == 1 ? "hasn’t" : "haven’t") loaded yet. Try again in a moment."
    }

    /// Says where to find the photo when no Crew got any of this class.
    static func cameraClosed(occurrenceID: String) {
        let photos = PhotoStore.shared.photos(forOccurrence: occurrenceID)
        guard let last = photos.last, sending.isEmpty, !crewsWithout(last).isEmpty, photos.allSatisfy({ crewsHaving($0).isEmpty }) else { return }
        Feedback.shared.done(PhotoPosting.hint)
    }
}
