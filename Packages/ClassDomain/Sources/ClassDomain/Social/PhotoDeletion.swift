import Foundation

/// Deleting a photo I posted: which Crews still have it, and what to say before and after. It goes from every
/// Crew it was posted to. The class counts as before, and my archive on this phone isn't touched.
public enum PhotoDeletion {
    /// The photo as one Crew has it.
    public struct Copy: Sendable, Hashable {
        public var crewID: String
        /// Its id in that Crew.
        public var photoID: String

        public init(crewID: String, photoID: String) {
            self.crewID = crewID
            self.photoID = photoID
        }
    }

    /// What there is to delete, in the order of my Crews. A Crew I left isn't among them: I can't change
    /// anything there, and it doesn't show my photos any more.
    ///
    /// - Parameter found: Crew → the photo's id there, from every place that knows of one (this week's posts,
    ///   my archive, which also knows of older ones).
    public static func copies(crewIDs: [String], found: [[String: String]]) -> [Copy] {
        crewIDs.flatMap { crewID -> [Copy] in
            var ids: [String] = []
            for photoID in found.compactMap({ $0[crewID] }) where !ids.contains(photoID) { ids.append(photoID) }
            return ids.map { Copy(crewID: crewID, photoID: $0) }
        }
    }

    /// More Crews than this aren't named one by one.
    static let mostNames = 3

    /// The question's words: what goes and what stays.
    ///
    /// - Parameters:
    ///   - keepsCopy: my archive on this phone has the photo (not after deleting the app, say).
    ///   - isFromEarlierWeek: friends' phones may have saved a weekly page with it by now.
    public static func message(crews: [String], keepsCopy: Bool, isFromEarlierWeek: Bool) -> String {
        let from = crews.count > mostNames ? "all \(crews.count) Crews you posted it to" : CancellationPosting.list(crews)
        var parts = ["It disappears from \(from), with its comments and reactions."]
        if isFromEarlierWeek { parts.append("A weekly page already saved on a friend’s phone can still show it.") }
        parts.append(keepsCopy ? "The class still counts like before, and your own copy stays in your calendar in Me."
                     : "The class still counts like before. This phone has no copy of its own, so the photo is gone for good.")
        parts.append("You can’t undo this.")
        return parts.joined(separator: " ")
    }

    /// Nil when it's gone everywhere, else which Crew still has it, and why.
    public static func problem(deletedFrom deleted: [String], failed: [(name: String, reason: String)]) -> String? {
        guard let first = failed.first else { return nil }
        let not = "Not deleted from \(CancellationPosting.list(failed.map(\.name))): \(first.reason)"
        return deleted.isEmpty ? not : "Deleted from \(CancellationPosting.list(deleted)). \(not)"
    }
}
