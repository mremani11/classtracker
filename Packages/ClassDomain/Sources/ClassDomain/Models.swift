import Foundation

/// Final status of one class session, as it leaves the phone.
///
/// Raw values match the tracker's `VisitRecord.Status` so the app's adapter can map with
/// `SessionStatus(rawValue: record.status.rawValue)`. The tracker's internal `watching`
/// state has no summary equivalent: a session is only summarised once it is no longer watched.
public enum SessionStatus: String, Codable, Sendable, Hashable, CaseIterable {
    /// Arrival and stay (including the leave) were seen.
    case verified
    /// Arrival seen, leave never seen; presence is capped at the scheduled end.
    case estimated
    /// The app was not running; the user tapped the backup reminder.
    ///
    /// Attendance for a late check-in is decided by minutes present, like any other session
    /// (half the scheduled minutes, grace windows applied). The check-in itself earns nothing.
    case lateCheckIn
    /// The app knows it was not watching and the user did not tap the reminder.
    /// Pending until resolved, or Missed once left unresolved for 24 h (see `Attendance`).
    /// Resolving it (a note or a photo) counts it as attended.
    case unverified
    /// The app was watching and the user stayed under half (or an Unverified timed out).
    case missed
}

/// What leaves the phone for one class session. Raw GPS never does.
///
/// `id` is the tracker's occurrence id (`meetingID:yyyyMMdd`), which is unique per member,
/// not across the group: anything that stores several members' summaries keys them by
/// `(memberID, id)` (see `key`).
public struct SessionSummary: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var memberID: String
    public var classID: String
    public var classLabel: String
    public var scheduledStart: Date
    public var scheduledEnd: Date
    /// Minutes present inside the grace window, from `Attendance.minutesPresent`.
    public var minutesPresent: Int
    public var status: SessionStatus
    /// Test classes (home, library) never count toward a bet.
    public var isTest: Bool
    /// Cancelled sessions are excluded from every score, streak and badge.
    public var isCancelled: Bool
    public var photoID: String?
    /// Free-text note the user gave to resolve an Unverified session.
    public var resolutionNote: String?

    public init(
        id: String,
        memberID: String,
        classID: String,
        classLabel: String,
        scheduledStart: Date,
        scheduledEnd: Date,
        minutesPresent: Int,
        status: SessionStatus,
        isTest: Bool = false,
        isCancelled: Bool = false,
        photoID: String? = nil,
        resolutionNote: String? = nil
    ) {
        self.id = id
        self.memberID = memberID
        self.classID = classID
        self.classLabel = classLabel
        self.scheduledStart = scheduledStart
        self.scheduledEnd = scheduledEnd
        self.minutesPresent = minutesPresent
        self.status = status
        self.isTest = isTest
        self.isCancelled = isCancelled
        self.photoID = photoID
        self.resolutionNote = resolutionNote
    }

    /// Scheduled length in whole minutes (rounded, to absorb floating-point noise).
    public var scheduledMinutes: Int {
        Int((scheduledEnd.timeIntervalSince(scheduledStart) / 60).rounded())
    }

    /// Group-wide unique key: occurrence ids only are unique per member.
    public var key: String { "\(memberID)|\(id)" }
}

public struct Member: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var displayName: String
    /// Missed classes auto-post to the circle feed by default. A member may opt out, but the
    /// leaderboard shows it (read this flag next to their standing). While it is on, the feed
    /// derives no missed-class and no lost-streak items for them (see `Feed`).
    public var optedOutOfMissedPosts: Bool
    /// Photos pinned to the member's profile (see `ProfilePins`), newest pin first.
    public var pinnedPhotos: [PinnedPhoto]

    public init(id: String, displayName: String, optedOutOfMissedPosts: Bool = false,
                pinnedPhotos: [PinnedPhoto] = []) {
        self.id = id
        self.displayName = displayName
        self.optedOutOfMissedPosts = optedOutOfMissedPosts
        self.pinnedPhotos = pinnedPhotos
    }

    enum CodingKeys: String, CodingKey { case id, displayName, optedOutOfMissedPosts, pinnedPhotos }

    /// Tolerates documents written before the opt-out or pins existed (missing key = opted in,
    /// no pins).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        optedOutOfMissedPosts = try c.decodeIfPresent(Bool.self, forKey: .optedOutOfMissedPosts) ?? false
        pinnedPhotos = try c.decodeIfPresent([PinnedPhoto].self, forKey: .pinnedPhotos) ?? []
    }
}

/// A circle of friends with their free-text agreement (the stakes) and scoring season.
///
/// `agreement` and `season` are the **baseline**: the settings in force before any
/// `SettingProposal` in the group's history. What is in force at a given moment is
/// `Proposals.resolve(baselineAgreement:baselineSeason:proposals:at:)` (or
/// `GroupSnapshot.settings(at:)`), never these fields alone.
///
/// Named `FriendGroup` rather than `Group` so it does not clash with `SwiftUI.Group`
/// in every view file that imports both modules.
public struct FriendGroup: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var memberIDs: [String]
    public var agreement: String
    /// Baseline group season (nil = none). Changed only through agreed proposals.
    public var season: Season?

    public init(id: String, name: String, memberIDs: [String], agreement: String, season: Season? = nil) {
        self.id = id
        self.name = name
        self.memberIDs = memberIDs
        self.agreement = agreement
        self.season = season
    }
}

/// A term (or block) used by the full-term badge.
///
/// `end` is exclusive: pass the moment the term is over (e.g. 00:00 on the day after the
/// last class day). Sessions starting in `[start, end)` belong to the term. `classID == nil`
/// applies the term to every class.
public struct TermRange: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var start: Date
    public var end: Date
    public var classID: String?

    public init(id: String, name: String, start: Date, end: Date, classID: String? = nil) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
        self.classID = classID
    }

    public func contains(_ date: Date) -> Bool { start <= date && date < end }
}

/// A user-set scoring season ("Second semester", 6 Jan – 30 Apr) with its own leaderboard and title.
///
/// Like `TermRange`, `end` is exclusive: pass the moment the season is over (e.g. 00:00 on the
/// day after its last day). Sessions whose scheduled start is in `[start, end)` count.
public struct Season: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var start: Date
    public var end: Date

    public init(id: String, name: String, start: Date, end: Date) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
    }

    /// A season must end after it starts.
    public var isValid: Bool { start < end }

    public func contains(_ date: Date) -> Bool { start <= date && date < end }

    /// `[start, end)`. An invalid season (end not after start) is empty.
    public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}
