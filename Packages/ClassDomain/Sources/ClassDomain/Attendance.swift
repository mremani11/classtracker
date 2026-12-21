import Foundation

/// One stretch of time the phone saw the user inside a class's place.
/// Mirrors the tracker's `PresenceInterval` field for field.
public struct PresenceInterval: Codable, Sendable, Hashable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }
}

/// How a session takes part in scoring at a given moment.
public enum ScoringState: Sendable, Hashable {
    /// Cancelled: excluded from numerator and denominator.
    case cancelled
    /// Test class: excluded from numerator and denominator.
    case test
    /// Unverified, unresolved, and still inside the 24 h window: excluded for now.
    case pending
    /// Counts in the denominator; `attended` says whether it counts in the numerator.
    case counted(attended: Bool)

    public var isCounted: Bool {
        if case .counted = self { return true }
        return false
    }

    public var isAttended: Bool {
        if case .counted(let attended) = self { return attended }
        return false
    }
}

/// Pure attendance rules. No clock, no I/O: every time-dependent rule takes `now`.
public enum Attendance {
    /// Presence up to 10 minutes before the scheduled start counts.
    public static let graceBefore: TimeInterval = 10 * 60
    /// Presence up to 5 minutes after the scheduled end counts.
    public static let graceAfter: TimeInterval = 5 * 60
    /// An Unverified session left unresolved this long after its scheduled end becomes Missed.
    public static let unverifiedDeadline: TimeInterval = 24 * 60 * 60

    /// `[start − 10 min, end + 5 min]`.
    public static func graceWindow(scheduledStart: Date, scheduledEnd: Date) -> DateInterval {
        DateInterval(start: scheduledStart.addingTimeInterval(-graceBefore),
                     end: scheduledEnd.addingTimeInterval(graceAfter))
    }

    /// Whole minutes present, from presence intervals clipped to the grace window.
    ///
    /// - `intervals`: closed stretches (arrival and leave both seen).
    /// - `openSince`: an arrival whose leave was never seen (the Estimated case). That stretch
    ///   is capped at the **scheduled end**, not at the end of the grace window.
    ///
    /// Overlapping intervals are merged so a minute is never counted twice (the tracker's own
    /// `VisitRecord.minutesPresent` sums them, which double-counts overlaps). The total is
    /// floored to whole minutes, as the tracker does. All minutes inside the window count
    /// toward hours, including the grace minutes, so a session can exceed its scheduled minutes.
    public static func minutesPresent(
        intervals: [PresenceInterval],
        openSince: Date? = nil,
        scheduledStart: Date,
        scheduledEnd: Date
    ) -> Int {
        let window = graceWindow(scheduledStart: scheduledStart, scheduledEnd: scheduledEnd)
        var pieces: [(start: Date, end: Date)] = intervals.compactMap { interval in
            let s = max(interval.start, window.start), e = min(interval.end, window.end)
            return s < e ? (s, e) : nil
        }
        if let open = openSince {
            let s = max(open, window.start), e = scheduledEnd
            if s < e { pieces.append((s, e)) }
        }
        pieces.sort { $0.start < $1.start }

        var total: TimeInterval = 0
        var current: (start: Date, end: Date)?
        for piece in pieces {
            if let c = current, piece.start <= c.end {
                current = (c.start, max(c.end, piece.end))
            } else {
                if let c = current { total += c.end.timeIntervalSince(c.start) }
                current = piece
            }
        }
        if let c = current { total += c.end.timeIntervalSince(c.start) }
        // Epsilon absorbs floating-point noise so 2700 s never floors to 44 min.
        return Int((total / 60 + 1e-9).rounded(.down))
    }

    /// The half rule: attended when minutes present ≥ half the scheduled minutes
    /// (25 of 50 attends, 24 of 50 does not). A zero-length session is never attended.
    public static func isAttended(minutesPresent: Int, scheduledMinutes: Int) -> Bool {
        scheduledMinutes > 0 && minutesPresent * 2 >= scheduledMinutes
    }

    /// Presence as a percentage of the scheduled minutes, capped at 100.
    public static func presencePercent(minutesPresent: Int, scheduledMinutes: Int) -> Double {
        guard scheduledMinutes > 0 else { return 0 }
        return min(100, Double(max(0, minutesPresent)) / Double(scheduledMinutes) * 100)
    }
}

extension SessionSummary {
    /// An Unverified session is resolved once the user attached a note or a photo.
    public var isResolved: Bool {
        (resolutionNote.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false)
            || photoID != nil
    }

    /// When an unresolved Unverified session turns into Missed.
    public var unverifiedDeadline: Date { scheduledEnd.addingTimeInterval(Attendance.unverifiedDeadline) }

    /// True while an Unverified session is unresolved and less than 24 h past its scheduled end.
    public func isPending(at now: Date) -> Bool {
        status == .unverified && !isResolved && !isCancelled && now < unverifiedDeadline
    }

    /// The status to show and score at `now`: an unresolved Unverified session becomes Missed
    /// exactly 24 h after its scheduled end. Nothing else is ever turned into Missed.
    public func effectiveStatus(at now: Date) -> SessionStatus {
        if status == .unverified && !isResolved && now >= unverifiedDeadline { return .missed }
        return status
    }

    public var meetsHalfRule: Bool {
        Attendance.isAttended(minutesPresent: minutesPresent, scheduledMinutes: scheduledMinutes)
    }

    public var presencePercent: Double {
        Attendance.presencePercent(minutesPresent: minutesPresent, scheduledMinutes: scheduledMinutes)
    }

    /// How this session counts at `now`.
    ///
    /// - Cancelled, then test, sessions are excluded.
    /// - Unresolved Unverified: pending for 24 h, then counted as not attended (Missed).
    /// - Resolved Unverified (a note or a photo): counted and **attended**, whatever the minutes.
    ///   The user's word (or photo) settles attendance; nobody claims minutes. Its
    ///   `minutesPresent` stays whatever the tracker measured (usually 0), so it adds little or
    ///   nothing to hours, the tiebreak.
    /// - Missed (from the tracker) is never attended, whatever the minutes say.
    /// - Every other session (Verified, Estimated, Late check-in) is attended by the half rule
    ///   on `minutesPresent`.
    public func scoringState(at now: Date) -> ScoringState {
        if isCancelled { return .cancelled }
        if isTest { return .test }
        if isPending(at: now) { return .pending }
        switch effectiveStatus(at: now) {
        case .missed: return .counted(attended: false)
        // Only a resolved Unverified gets here: unresolved ones are pending or effectively Missed.
        case .unverified: return .counted(attended: true)
        case .verified, .estimated, .lateCheckIn: return .counted(attended: meetsHalfRule)
        }
    }
}
