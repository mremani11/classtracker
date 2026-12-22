import Foundation
import ClassDomain
import ClassSync

/// Which of my Crews got which of my class photos, from the archive (`PhotoRecord`). Pure, so
/// `CrewSyncTests` covers it on CI.
///
/// - A photo taken since several Crews went to the Crews in `sharedCrewPhotoIDs` (possibly none).
/// - A photo from before (no `sharedCrewPhotoIDs`) belongs to the one circle of the time
///   (`legacyGroupID`), if it was posted at all.
///
/// My own summaries (Home, my calendar) carry the archive's id (`PhotoRecord.id`). What a Crew gets
/// carries the photo's id there (`photos/{id}`, as in its feed).
enum CrewPhotoSharing {
    /// The photos this Crew has, for what it gets of my sessions (`CrewFanout.summaries(_:photos:)`).
    static func photos(in groupID: String, records: [PhotoRecord], legacyGroupID: String?) -> [CrewPhoto] {
        records.compactMap { r in
            sharedID(of: r, in: groupID, legacyGroupID: legacyGroupID).map {
                CrewPhoto(archiveID: r.id, sessionID: r.occurrenceID, takenAt: r.takenAt, sharedID: $0)
            }
        }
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
