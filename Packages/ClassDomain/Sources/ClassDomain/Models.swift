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
    /// An in-app camera photo taken during the class's photo window (5 min before start to 5 min
    /// after end). Its presence counts the session as attended and earns the Verified ✓ seal,
    /// with or without location (see `AttendanceProof`). In a Crew's snapshot it is the photo's id in
    /// that Crew, as in its feed (`CrewFanout`; from an older build, an id nobody there can look up). In my
    /// own sessions on my phone it is my archive's id.
    public var photoID: String?
    /// An in-class photo exists, but this Crew didn't get it, so there is no `photoID` here
    /// (several Crews: the photo goes only to the Crews its taker picks). Counts exactly like a
    /// `photoID` (see `hasClassPhoto`). False on everything written before this existed.
    public var classPhotoTaken: Bool
    /// Free-text note the user gave to resolve an Unverified session.
    public var resolutionNote: String?
    /// The member marked this class "Not on this week" (`NotOnThisWeek`): it doesn't count for or
    /// against them, like a cancellation but with no vote, and it never asks "Were you there?".
    /// Synced to every Crew, so friends see it was changed. False on everything written before.
    public var notOnThisWeek: Bool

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
        resolutionNote: String? = nil,
        classPhotoTaken: Bool = false,
        notOnThisWeek: Bool = false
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
        self.classPhotoTaken = classPhotoTaken
        self.notOnThisWeek = notOnThisWeek
    }

    enum CodingKeys: String, CodingKey {
        case id, memberID, classID, classLabel, scheduledStart, scheduledEnd, minutesPresent, status
        case isTest, isCancelled, photoID, classPhotoTaken, resolutionNote, notOnThisWeek
    }

    /// Tolerates summaries encoded before `classPhotoTaken` or `notOnThisWeek` existed (e.g. a
    /// stored publish ledger).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        memberID = try c.decode(String.self, forKey: .memberID)
        classID = try c.decode(String.self, forKey: .classID)
        classLabel = try c.decode(String.self, forKey: .classLabel)
        scheduledStart = try c.decode(Date.self, forKey: .scheduledStart)
        scheduledEnd = try c.decode(Date.self, forKey: .scheduledEnd)
        minutesPresent = try c.decode(Int.self, forKey: .minutesPresent)
        status = try c.decode(SessionStatus.self, forKey: .status)
        isTest = try c.decode(Bool.self, forKey: .isTest)
        isCancelled = try c.decode(Bool.self, forKey: .isCancelled)
        photoID = try c.decodeIfPresent(String.self, forKey: .photoID)
        classPhotoTaken = try c.decodeIfPresent(Bool.self, forKey: .classPhotoTaken) ?? false
        resolutionNote = try c.decodeIfPresent(String.self, forKey: .resolutionNote)
        notOnThisWeek = try c.decodeIfPresent(Bool.self, forKey: .notOnThisWeek) ?? false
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
    /// Photos pinned to the member's profile (see `ProfilePins`), newest pin first.
    public var pinnedPhotos: [PinnedPhoto]
    /// Profile picture: a small square JPEG (about 160 px, ≤ 20 KB), shared with every Crew the
    /// member is in. Nil = none (screens draw the silhouette, never initials).
    public var profilePicture: Data?
    /// Up to 3 badge kinds the member wears on their profile picture (`WornBadges`), in the order
    /// they chose. Shared with every Crew they're in. Empty = none.
    public var wornBadges: [BadgeKind]
    /// When they joined this Crew, by the server's clock. Nil: not known (yet).
    public var joinedAt: Date?
    /// How many classes they have on each of the coming days. Nil: their app is from before it shared that, or the
    /// Crew's server doesn't take it yet; then a class without a result counts for nothing.
    public var due: DueClasses?

    public init(id: String, displayName: String, pinnedPhotos: [PinnedPhoto] = [], profilePicture: Data? = nil,
                wornBadges: [BadgeKind] = [], joinedAt: Date? = nil, due: DueClasses? = nil) {
        self.id = id
        self.displayName = displayName
        self.pinnedPhotos = pinnedPhotos
        self.profilePicture = profilePicture
        self.wornBadges = wornBadges
        self.joinedAt = joinedAt
        self.due = due
    }

    /// `optedOutOfMissedPosts` is gone (missed classes are no longer posted). Documents that
    /// still carry it decode fine: unknown keys are ignored.
    enum CodingKeys: String, CodingKey { case id, displayName, pinnedPhotos, profilePicture, wornBadges, joinedAt, due }

    /// Tolerates documents written before pins, pictures or worn badges existed (missing key =
    /// none), and badge kinds from a newer app (skipped).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        pinnedPhotos = try c.decodeIfPresent([PinnedPhoto].self, forKey: .pinnedPhotos) ?? []
        profilePicture = try c.decodeIfPresent(Data.self, forKey: .profilePicture)
        wornBadges = WornBadges.kinds(from: (try? c.decodeIfPresent([String].self, forKey: .wornBadges)) ?? [])
        joinedAt = try c.decodeIfPresent(Date.self, forKey: .joinedAt)
        due = (try? c.decodeIfPresent(DueClasses.self, forKey: .due)) ?? nil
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
    /// Who made the Crew: the only one who can remove somebody. Nil: not known.
    public var createdBy: String?

    public init(id: String, name: String, memberIDs: [String], agreement: String, season: Season? = nil, createdBy: String? = nil) {
        self.id = id
        self.name = name
        self.memberIDs = memberIDs
        self.agreement = agreement
        self.season = season
        self.createdBy = createdBy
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
