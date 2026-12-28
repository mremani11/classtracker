import Foundation

/// Whose results aren't in yet. Without location a skipped class only gets a result when that person's own app
/// runs (`Backfill`), so until then their friends see the classes they went to and nothing else: 100%.
///
/// Friends have no timetable of anyone else. This looks at what already reached them: a class someone had in each of
/// two weeks in a row is expected again. It's missing when it should be over, no result came, and nothing shows
/// that their app has run since (a later class with a result, a photo, a reaction or a comment). Pure.
///
/// It's careful, not complete. A class every two weeks, somebody's first two weeks and a phone that stayed silent
/// for more than two weeks are never called missing. A class that has just gone from a timetable can be called
/// missing until that person's next sign of life, for two weeks at most.
public enum ResultsIn {
    /// On the running week nothing is called missing before an unsure class would have become a miss: opening the
    /// app in the evening is normal.
    public static let patience = Attendance.unverifiedDeadline

    /// How many classes in `week` have no result yet, by member. Members with everything in aren't in it.
    ///
    /// - Parameters:
    ///   - lastSigns: when each member's app was last known to run, besides their class results.
    ///   - patience: how long after a class its result may take.
    public static func missing(memberIDs: [String], sessions: [SessionSummary], lastSigns: [String: Date] = [:],
                               in week: DateInterval, calendar: Calendar, at now: Date,
                               patience: TimeInterval = 0) -> [String: Int] {
        let earlier = (1...3).map { n -> DateInterval in
            let start = calendar.date(byAdding: .day, value: -7 * n, to: week.start) ?? week.start
            return Scoring.weekInterval(containing: start, calendar: calendar)
        }
        func isIn(_ s: SessionSummary, _ w: DateInterval) -> Bool { w.start <= s.scheduledStart && s.scheduledStart < w.end }

        let byMember = Dictionary(grouping: sessions.filter { !$0.isTest }, by: \.memberID)
        var out: [String: Int] = [:]
        for id in Set(memberIDs) {
            let mine = byMember[id] ?? []
            let past = earlier.map { w in mine.filter { isIn($0, w) } }
            // Last week and the one before. A silent last week: the two before that.
            let back = past[0].isEmpty ? 2 : 1
            let pattern = Dictionary(grouping: past[back - 1], by: \.classID)
            let before = Dictionary(grouping: past[back], by: \.classID)
            let here = Dictionary(grouping: mine.filter { isIn($0, week) }, by: \.classID)
            // "Not on this week" can be marked ahead, so it says nothing about later.
            let lastResult = mine.filter { !$0.notOnThisWeek && $0.scheduledEnd <= now }.map(\.scheduledEnd).max()
            let lastSign = max(lastSigns[id] ?? .distantPast, lastResult ?? .distantPast)

            var missing = 0
            for (classID, list) in pattern {
                let expected = min(list.count, before[classID]?.count ?? 0)
                let silent = list.filter { s in
                    guard let end = calendar.date(byAdding: .day, value: 7 * back, to: s.scheduledEnd) else { return false }
                    return end > lastSign && end.addingTimeInterval(Attendance.photoWindowAfter + patience) <= now
                }.count
                missing += min(max(0, expected - (here[classID]?.count ?? 0)), silent)
            }
            if missing > 0 { out[id] = missing }
        }
        return out
    }

    /// For a week that is over: the missing ones and those still unsure ("Were you there?"), by member.
    static func open(memberIDs: [String], sessions: [SessionSummary], lastSigns: [String: Date],
                     in week: DateInterval, calendar: Calendar, at now: Date) -> [String: Int] {
        var out = missing(memberIDs: memberIDs, sessions: sessions, lastSigns: lastSigns, in: week, calendar: calendar, at: now)
        for id in memberIDs {
            let unsure = Scoring.score(for: id, sessions: sessions, in: week, at: now).pendingCount
            if unsure > 0 { out[id, default: 0] += unsure }
        }
        return out
    }
}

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
