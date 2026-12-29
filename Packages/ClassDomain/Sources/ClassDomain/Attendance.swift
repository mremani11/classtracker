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
    /// "Were you there?" can be answered until then. Also what saving an answer goes by.
    public static func canAnswer(scheduledEnd: Date, at now: Date) -> Bool {
        now < scheduledEnd.addingTimeInterval(unverifiedDeadline)
    }

    /// The in-app camera opens 5 minutes before the scheduled start …
    public static let photoWindowBefore: TimeInterval = 5 * 60
    /// … and closes 5 minutes after the scheduled end.
    public static let photoWindowAfter: TimeInterval = 5 * 60

    /// `[start − 5 min, end + 5 min]`: when an in-app photo counts as taken during the class.
    /// Location plays no part: the camera works here even with location off or denied.
    public static func photoWindow(scheduledStart: Date, scheduledEnd: Date) -> DateInterval {
        DateInterval(start: scheduledStart.addingTimeInterval(-photoWindowBefore),
                     end: max(scheduledStart, scheduledEnd).addingTimeInterval(photoWindowAfter))
    }

    /// True when `date` falls inside the photo window (both ends included).
    public static func isInPhotoWindow(_ date: Date, scheduledStart: Date, scheduledEnd: Date) -> Bool {
        photoWindow(scheduledStart: scheduledStart, scheduledEnd: scheduledEnd).contains(date)
    }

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

/// What backs an attended session. A session can have several kinds of proof; the Crew sees a
/// **Verified ✓ seal** whenever it has a `photo`, with or without `location` (see `PRODUCT.md`,
/// "How a class counts"). The seal is a badge on top of "Attended", not a separate status: it
/// changes nothing in scoring.
public struct AttendanceProof: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// The tracker saw you there for at least half the class (Verified, Estimated or Late
    /// check-in status, half rule met on measured minutes).
    public static let location = AttendanceProof(rawValue: 1 << 0)
    /// An in-app photo taken during the photo window (`Attendance.photoWindow`).
    public static let photo = AttendanceProof(rawValue: 1 << 1)
    /// A note resolving an Unverified session ("phone died, I was there").
    public static let note = AttendanceProof(rawValue: 1 << 2)
}

extension SessionSummary {
    /// An in-app photo was taken during this class's photo window. `photoID` is only ever set
    /// from the in-app camera, which works only inside that window (the app checks the time
    /// before attaching it), so its presence is the proof. In a Crew that didn't get the photo,
    /// `classPhotoTaken` says the same without a photo id (summaries written before several
    /// Crews only have the id).
    public var hasClassPhoto: Bool { classPhotoTaken || photoID != nil }

    /// Whether a non-empty resolution note is attached.
    public var hasResolutionNote: Bool {
        resolutionNote.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
    }

    /// An Unverified session is resolved once the user attached a note or a photo.
    public var isResolved: Bool { hasResolutionNote || hasClassPhoto }

    /// The tracker's measured minutes meet the half rule on a status that comes from location
    /// (Verified, Estimated, Late check-in). Missed and Unverified never count as location.
    public var locationAttended: Bool {
        switch status {
        case .verified, .estimated, .lateCheckIn: return meetsHalfRule
        case .unverified, .missed: return false
        }
    }

    /// Every kind of proof this session has, whatever its scoring state.
    public var proof: AttendanceProof {
        var p: AttendanceProof = []
        if locationAttended { p.insert(.location) }
        if hasClassPhoto { p.insert(.photo) }
        if status == .unverified && hasResolutionNote { p.insert(.note) }
        return p
    }

    /// An in-class photo, with or without location: the Crew sees the Verified ✓ seal.
    /// Cancelled, "Not on this week" and test sessions never get one.
    public var hasVerifiedSeal: Bool {
        !isCancelled && !notOnThisWeek && !isTest && proof.contains(.photo)
    }

    /// When an unresolved Unverified session turns into Missed.
    public var unverifiedDeadline: Date { scheduledEnd.addingTimeInterval(Attendance.unverifiedDeadline) }

    /// True while an Unverified session is unresolved and less than 24 h past its scheduled end.
    /// A class marked "Not on this week" is never pending, and one known only by number not before the middle
    /// of its day.
    public func isPending(at now: Date) -> Bool {
        status == .unverified && !isResolved && !isCancelled && !notOnThisWeek && now < unverifiedDeadline
            && (!isUnreported || now >= scheduledStart)
    }

    /// The status to show and score at `now`: an unresolved Unverified session becomes Missed
    /// exactly 24 h after its scheduled end. Nothing else is ever turned into Missed (a class
    /// marked "Not on this week" never is).
    public func effectiveStatus(at now: Date) -> SessionStatus {
        if status == .unverified && !isResolved && !notOnThisWeek && now >= unverifiedDeadline { return .missed }
        return status
    }

    public var meetsHalfRule: Bool {
        Attendance.isAttended(minutesPresent: minutesPresent, scheduledMinutes: scheduledMinutes)
    }

    public var presencePercent: Double {
        Attendance.presencePercent(minutesPresent: minutesPresent, scheduledMinutes: scheduledMinutes)
    }

    /// How this session counts at `now` ("How a class counts" in `docs/PRODUCT.md`).
    ///
    /// - Cancelled and "Not on this week" sessions, then test sessions, are excluded (a not-on
    ///   class reads as `.cancelled`: out of attended and scheduled alike; `notOnThisWeek` tells
    ///   screens which it was).
    /// - **An in-class photo counts the session as attended**, whatever the tracker says
    ///   (Missed, Unverified, or under half the minutes): location is not needed.
    /// - Unresolved Unverified: pending for 24 h, then counted as not attended (Missed).
    /// - Resolved Unverified (a note or a photo): counted and **attended**, whatever the minutes.
    /// - Missed (from the tracker) without a photo is never attended.
    /// - Every other session (Verified, Estimated, Late check-in) is attended by the half rule
    ///   on `minutesPresent`.
    ///
    /// **Hours come only from location.** `minutesPresent` is always what the tracker measured;
    /// a photo or a note never adds minutes. So a photo-only class counts as attended with 0 hours
    /// (or whatever little the tracker did see), which changes no rank.
    public func scoringState(at now: Date) -> ScoringState {
        if isCancelled || notOnThisWeek { return .cancelled }
        if isTest || (isUnreported && now < scheduledStart) { return .test }   // its day has yet to come
        if hasClassPhoto { return .counted(attended: true) }
        if isPending(at: now) { return .pending }
        switch effectiveStatus(at: now) {
        case .missed: return .counted(attended: false)
        // Only a resolved Unverified gets here: unresolved ones are pending or effectively Missed.
        case .unverified: return .counted(attended: true)
        case .verified, .estimated, .lateCheckIn: return .counted(attended: meetsHalfRule)
        }
    }
}
