import Foundation

/// "The class was cancelled" goes to every Crew I'm in: who still has to get it, and what to say when
/// one didn't.
public enum CancellationPosting {
    /// The Crews (in the given order) without my cancellation of this class. A Crew that hasn't loaded
    /// counts as without: its server knows better.
    public static func crewsWithout(sessionID: String, by memberID: String, crewIDs: [String],
                                    cancellations: [String: [Cancellation]]) -> [String] {
        crewIDs.filter { id in
            !(cancellations[id] ?? []).contains { $0.posterID == memberID && $0.sessionID == sessionID }
        }
    }

    /// Nil when every Crew has it.
    public static func problem(posted: [String], failed: [(name: String, reason: String)]) -> String? {
        guard let first = failed.first else { return nil }
        let not = "Not posted to \(list(failed.map(\.name))): \(first.reason)"
        return posted.isEmpty ? not : "Posted to \(list(posted)). \(not)"
    }

    /// "A", "A and B", "A, B and C".
    public static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}

extension Cancellations {
    /// Whether a class can be said to be cancelled now: from 7 days before it starts until 24 h after it ends.
    public static func canPost(scheduledStart: Date, scheduledEnd: Date, at now: Date) -> Bool {
        now >= scheduledStart.addingTimeInterval(-postAheadWindow) && now <= scheduledEnd.addingTimeInterval(postAfterWindow)
    }
}
