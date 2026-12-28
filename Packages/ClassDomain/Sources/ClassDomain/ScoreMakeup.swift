import Foundation

/// What a score is made of that friends can't see in "8 of 9".
public struct ScoreMakeup: Sendable, Hashable {
    /// Classes that count because of a note, and nothing else.
    public var notes: Int
    /// Classes marked "Not on this week", also those still to come.
    public var off: Int

    public init(notes: Int = 0, off: Int = 0) {
        self.notes = notes
        self.off = off
    }

    public init(of memberID: String, sessions: [SessionSummary], in interval: DateInterval, at now: Date) {
        self.init()
        for s in sessions where s.memberID == memberID && !s.isTest
            && interval.start <= s.scheduledStart && s.scheduledStart < interval.end {
            if s.notOnThisWeek {
                off += 1
            } else if s.proof == .note, s.scoringState(at: now).isAttended {
                notes += 1
            }
        }
    }
}
