import Foundation
import ClassDomain
import ClassSync

/// Which of my Crews got which of my class photos, from the archive (`PhotoRecord`). Pure, so
/// `CrewSyncTests` covers it on CI.
///
/// - A photo taken since several Crews went to the Crews in `sharedCrewPhotoIDs` (possibly none).
/// - A photo from before (no `sharedCrewPhotoIDs`) belongs to the one circle of the time
///   (`legacyGroupID`), as old builds wrote it there, so that Crew's summaries don't change.
/// - A photo id the archive doesn't know (e.g. an old resolution) is treated the same way.
enum CrewPhotoSharing {
    /// The Crews that have this photo.
    static func crews(of record: PhotoRecord, legacyGroupID: String?) -> Set<String> {
        if let shared = record.sharedCrewPhotoIDs { return Set(shared.keys) }
        return legacyGroupID.map { [$0] } ?? []
    }

    /// Local photo id → the Crews that have it, for every photo my summaries point at
    /// (`CrewFanout.summaries(_:forCrew:photoCrews:)`).
    static func photoCrews(for summaries: [SessionSummary], records: [PhotoRecord],
                           legacyGroupID: String?) -> [String: Set<String>] {
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [String: Set<String>] = [:]
        for id in Set(summaries.compactMap(\.photoID)) {
            if let record = byID[id] {
                out[id] = crews(of: record, legacyGroupID: legacyGroupID)
            } else {
                out[id] = legacyGroupID.map { [$0] } ?? []
            }
        }
        return out
    }

    /// Every Crew that has the photo post `itemID` (`FeedItem.id`, from any of them) → the photo's id
    /// there. Empty when it isn't one of my archive's.
    static func copies(ofItem itemID: String, records: [PhotoRecord], legacyGroupID: String?) -> [String: String] {
        for r in records {
            let ids: [String: String]
            if let shared = r.sharedCrewPhotoIDs {
                ids = shared
            } else if let legacyGroupID, let id = r.sharedPhotoID {
                ids = [legacyGroupID: id]
            } else {
                continue
            }
            if ids.values.contains(where: { FeedItem.photoID($0) == itemID }) { return ids }
        }
        return [:]
    }

    /// The photo's id in one Crew, or nil if that Crew never got it.
    static func sharedID(of record: PhotoRecord, in groupID: String, legacyGroupID: String?) -> String? {
        if let shared = record.sharedCrewPhotoIDs { return shared[groupID] }
        return groupID == legacyGroupID ? record.sharedPhotoID : nil
    }
}
