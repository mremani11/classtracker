import Foundation

/// Results, answers or photos that were saved and can't be read are not the same as none. `lostUntil`: up to when
/// they're lost (nil: everything can be read). For a class that was over by then, no result, no answer and no
/// photo say nothing: it's never Missed because of that.
///
/// What is there still counts: a photo, a note or minutes seen by location. What is saved afterwards is complete
/// again, so later classes follow the ordinary rules.
public enum LostResults {
    /// Whether nothing on record for this class only means that it can't be read.
    public static func isUnknown(scheduledEnd: Date, lostUntil: Date?) -> Bool {
        lostUntil.map { scheduledEnd <= $0 } ?? false
    }

    /// My summaries without the ones that would say, now or once their 24 hours are over, that I wasn't there,
    /// while what proves otherwise may be lost. They aren't sent either: Crews keep what they have, which may be
    /// better, or an Unsure that becomes Missed there unless I answer.
    public static func known(_ mine: [SessionSummary], lostUntil: Date?, at now: Date) -> [SessionSummary] {
        mine.filter { s in
            guard isUnknown(scheduledEnd: s.scheduledEnd, lostUntil: lostUntil) else { return true }
            switch s.scoringState(at: now) {
            case .pending, .counted(attended: false): return false
            case .counted(attended: true), .cancelled, .test: return true
            }
        }
    }
}

/// Why a class that is over has no result, when that isn't because I missed it.
public enum MissingResult: String, Sendable, Hashable {
    /// What was saved can't be read (`LostResults`).
    case unreadable
    /// My results aren't here yet, or were last loaded before its 24 hours were over.
    case notLoaded
    /// The tracker never finished its record, in a week from before `UnfinishedClass.since`. Later ones get a result.
    case unfinished
}

/// What is known about my results, for a class that has none. It's Missed for want of one only when they were
/// loaded and could be read.
public struct ResultsState: Sendable, Hashable {
    /// When they were loaded.
    public var loadedAt: Date
    /// `LostResults`.
    public var lostUntil: Date?
    /// Classes whose record the tracker hasn't finished. The score doesn't count them either.
    public var unfinished: Set<String>

    public init(loadedAt: Date, lostUntil: Date? = nil, unfinished: Set<String> = []) {
        self.loadedAt = loadedAt
        self.lostUntil = lostUntil
        self.unfinished = unfinished
    }

    /// Everything is here.
    public static let complete = ResultsState(loadedAt: .distantFuture)
    public static let notLoaded = ResultsState(loadedAt: .distantPast)

    public var isLoaded: Bool { loadedAt > .distantPast }

    /// Why this class, over and without a result, isn't Missed. Nil: the ordinary rule goes, "Were you there?"
    /// for 24 hours and Missed after that. Also a lost one can be answered for 24 hours: Crews may have it as Unsure.
    public func missing(_ id: String, scheduledEnd: Date, at now: Date) -> MissingResult? {
        if LostResults.isUnknown(scheduledEnd: scheduledEnd, lostUntil: lostUntil) { return .unreadable }
        if Attendance.canAnswer(scheduledEnd: scheduledEnd, at: now) { return nil }
        if Attendance.canAnswer(scheduledEnd: scheduledEnd, at: loadedAt) { return .notLoaded }
        return unfinished.contains(id) ? .unfinished : nil
    }
}
