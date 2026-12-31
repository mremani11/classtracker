import Foundation
import ClassDomain
import ClassSync

/// Collection names, document ids and field mapping for the friends-week Firestore database.
/// The layout is documented in `docs/firebase.md`; the rules in `firebase/firestore.rules`
/// check the same names and fields. Change all three together.
///
/// Pure Swift (no Firebase types) so it is unit-tested on the simulator. Dates go in as `Date`
/// (Firestore stores a Timestamp) and photos as `Data` (Firestore stores Bytes). Callers turn
/// Timestamps back into `Date` before decoding (`FirebaseSync.plain(_:)`).
enum FirestoreLayout {
    static let schemaVersion = 1

    static let inviteCodes = "inviteCodes"
    static let groups = "groups"
    static let members = "members"
    static let summaries = "summaries"
    static let photos = "photos"

    /// Largest JPEG accepted inside a photo doc (the rules allow up to 150 000 bytes;
    /// `PhotoProcessing` makes at most 110 KB). Firestore's hard limit is 1 MiB per document.
    static let maxPhotoBytes = 150_000
    /// Largest selfie JPEG inside a photo doc (`selfie`, stage 5): the rules allow 40 000 bytes; the
    /// app aims for ~20 KB.
    static let maxSelfieBytes = PhotoBudget.maxSelfieBytes
    static let selfieField = "selfie"

    /// `{memberID}_{occurrenceID}`: one doc per member and session, so re-publishing overwrites.
    /// The rules check the `{uid}_` prefix. Firestore ids may not contain `/`.
    static func summaryDocID(memberID: String, occurrenceID: String) -> String {
        "\(memberID)_\(occurrenceID.replacingOccurrences(of: "/", with: "_"))"
    }

    /// `{memberID}_{uuid}`.
    static func newPhotoDocID(memberID: String) -> String {
        "\(memberID)_\(UUID().uuidString)"
    }

    // MARK: - groups/{groupId}

    static func groupFields(name: String, inviteCode: String, createdBy: String) -> [String: Any] {
        ["name": name, "inviteCode": inviteCode, "createdBy": createdBy, "agreement": "",
         "schemaVersion": schemaVersion]
    }

    /// `memberIDs` come from the members subcollection, not from the group doc.
    static func group(id: String, fields: [String: Any], memberIDs: [String]) -> FriendGroup {
        FriendGroup(id: id, name: fields["name"] as? String ?? "Crew", memberIDs: memberIDs,
                    agreement: fields["agreement"] as? String ?? "", createdBy: fields["createdBy"] as? String)
    }

    // MARK: - inviteCodes/{code}

    static func inviteCodeFields(groupID: String, createdBy: String) -> [String: Any] {
        ["groupId": groupID, "createdBy": createdBy]
    }

    // MARK: - groups/{groupId}/members/{uid}

    /// `joinCode` is how the rules let a non-member add themselves: it must name an
    /// `inviteCodes` doc pointing at this group.
    static func memberFields(displayName: String, joinCode: String) -> [String: Any] {
        ["displayName": displayName, "joinCode": joinCode]
    }

    /// `fields` with Timestamps already turned into `Date` (`FirebaseSync.plain`), for the pins.
    static func member(id: String, fields: [String: Any]) -> Member {
        // A retired `optedOutOfMissedPosts` field on older docs is ignored.
        Member(id: id, displayName: fields["displayName"] as? String ?? "Someone",
               pinnedPhotos: pinnedPhotos(fields["pinnedPhotos"]),
               profilePicture: profilePicture(fields[profilePictureField]),
               wornBadges: wornBadges(fields[wornBadgesField]),
               joinedAt: fields["joinedAt"] as? Date, due: due(fields[dueField]))
    }

    /// How many classes I have on each of the next 35 days (`DueClasses`), on my member doc in each Crew:
    /// `{ from: "20261228", zone: "America/Toronto", days: "0230…", away: ["20261001-20261110"] }`. One digit per day.
    static let dueField = "due"

    static func dueFields(_ due: DueClasses) -> [String: Any] {
        var f: [String: Any] = ["from": due.from.compact, "zone": due.zone, "days": due.days.map(String.init).joined()]
        if !due.absences.isEmpty { f["away"] = due.absences.map { "\($0.first.compact)-\($0.back.compact)" } }
        return f
    }

    /// Nil when it isn't there or can't be read: then no class of theirs is missed for want of a result.
    static func due(_ value: Any?) -> DueClasses? {
        guard let f = value as? [String: Any], let from = (f["from"] as? String).flatMap(CalendarDay.init(compact:)),
              let zone = f["zone"] as? String, TimeZone(identifier: zone) != nil, let days = f["days"] as? String else { return nil }
        let counts = days.compactMap(\.wholeNumberValue)
        guard counts.count == days.count else { return nil }
        let absences = (f["away"] as? [Any] ?? []).compactMap { value -> DueClasses.Absence? in
            let parts = (value as? String ?? "").split(separator: "-").compactMap { CalendarDay(compact: String($0)) }
            return parts.count == 2 && parts[0] < parts[1] ? .init(first: parts[0], back: parts[1]) : nil
        }
        return DueClasses(from: from, zone: zone, days: counts, absences: absences)
    }

    /// The badges I wear on my picture (stage 8): a list of at most 3 `BadgeKind` raw values on my
    /// member doc in each Crew. Missing = none.
    static let wornBadgesField = "wornBadges"

    /// Unknown kinds (a newer app's) are skipped, duplicates dropped, at most 3.
    static func wornBadges(_ value: Any?) -> [BadgeKind] {
        guard let list = value as? [Any] else { return [] }
        return WornBadges.kinds(from: list.compactMap { $0 as? String })
    }

    /// The whole list, replaced (only I write my doc). An empty list means none.
    static func wornBadgesUpdate(_ kinds: [BadgeKind]) -> [String: Any] {
        [wornBadgesField: WornBadges.kinds(from: kinds.map(\.rawValue)).map(\.rawValue)]
    }

    /// My profile picture on my member doc in each Crew: a small JPEG as Bytes.
    static let profilePictureField = "profilePicture"
    /// Largest picture the rules accept. The app makes them ≤ `ProfilePicture.maxBytes` (20 KB).
    static let maxProfilePictureBytes = 30_000

    /// The picture's bytes, or nil (none, empty, wrong type, or over the cap).
    static func profilePicture(_ value: Any?) -> Data? {
        guard let data = value as? Data, !data.isEmpty, data.count <= maxProfilePictureBytes else { return nil }
        return data
    }

    // MARK: - groups/{groupId}/summaries/{uid_occurrenceId}

    static func summaryFields(_ s: SessionSummary) -> [String: Any] {
        var f: [String: Any] = [
            "memberId": s.memberID,
            "occurrenceId": s.id,
            "classId": s.classID,
            "classLabel": s.classLabel,
            "scheduledStart": s.scheduledStart,
            "scheduledEnd": s.scheduledEnd,
            "minutesPresent": s.minutesPresent,
            "status": s.status.rawValue,
            "isTest": s.isTest,
            "isCancelled": s.isCancelled,
            "schemaVersion": schemaVersion,
        ]
        if let photo = s.photoID { f["photoId"] = photo }
        // Only where it adds something: in a Crew that didn't get the photo (`CrewFanout` never
        // sets both). Summaries with a photo id keep the old shape, which rules pasted before
        // several Crews still accept.
        if s.classPhotoTaken { f["hasClassPhoto"] = true }
        if let note = s.resolutionNote { f["resolutionNote"] = note }
        // "Not on this week" (stage 7): only when set. It also writes `isCancelled: true`, so a
        // build from before stage 7 scores it as the cancellation it is (excluded both ways) and
        // never turns it into Missed. `summary(fields:)` reads the pair back as not-on only.
        if s.notOnThisWeek {
            f["notOn"] = true
            f["isCancelled"] = true
        }
        return f
    }

    /// Nil when a required field is missing or has the wrong type (e.g. a newer schema).
    static func summary(fields f: [String: Any]) -> SessionSummary? {
        guard let memberID = f["memberId"] as? String,
              let id = f["occurrenceId"] as? String,
              let classID = f["classId"] as? String,
              let label = f["classLabel"] as? String,
              let start = f["scheduledStart"] as? Date,
              let end = f["scheduledEnd"] as? Date,
              let minutes = (f["minutesPresent"] as? NSNumber)?.intValue,
              let statusRaw = f["status"] as? String,
              let status = SessionStatus(rawValue: statusRaw)
        else { return nil }
        let notOn = (f["notOn"] as? NSNumber)?.boolValue ?? false
        return SessionSummary(id: id, memberID: memberID, classID: classID, classLabel: label,
                              scheduledStart: start, scheduledEnd: end, minutesPresent: minutes,
                              status: status,
                              isTest: (f["isTest"] as? NSNumber)?.boolValue ?? false,
                              isCancelled: !notOn && ((f["isCancelled"] as? NSNumber)?.boolValue ?? false),
                              photoID: f["photoId"] as? String,
                              resolutionNote: f["resolutionNote"] as? String,
                              classPhotoTaken: (f["hasClassPhoto"] as? NSNumber)?.boolValue ?? false,
                              notOnThisWeek: notOn)
    }

    // MARK: - groups/{groupId}/photos/{uid_uuid}

    /// `selfie`: the optional small front-camera JPEG (stage 5), only when there is one.
    static func photoFields(memberID: String, jpeg: Data, selfie: Data? = nil, metadata: PhotoMetadata) -> [String: Any] {
        var f: [String: Any] = ["memberId": memberID, "jpeg": jpeg, "takenAt": metadata.takenAt,
                                "schemaVersion": schemaVersion]
        if let s = metadata.sessionID { f["sessionId"] = s }
        if let c = metadata.classID { f["classId"] = c }
        if let selfie, !selfie.isEmpty { f[selfieField] = selfie }
        return f
    }

    // MARK: - Snapshot

    /// What `observeGroup` yields, normalised like `FakeSync` (`GroupSnapshot.normalise()`: sorted by
    /// start, member, id, with cancellations applied). Summaries and photo posts of people who left
    /// stay in Firestore but are dropped here. `proposalAcceptedAt` (proposal id → latest acceptance)
    /// settles proposals whose last two acceptances raced (`settleRacedAcceptances`). Agreed ones must have their
    /// acceptances (`Proposals.confirmed`).
    static func snapshot(groupID: String, groupFields: [String: Any], members: [Member],
                         summaries: [SessionSummary], posts: [FeedItem] = [], reactions: [Reaction] = [],
                         comments: [Comment] = [], proposals: [SettingProposal] = [],
                         proposalAcceptedAt: [String: Date] = [:], cancellations: [Cancellation] = [],
                         signatures: [AgreementSignature] = [], loaded: SnapshotParts = .all,
                         summariesSince: Date? = nil, knowsMembers: Bool = true, heardUntil: Date? = nil,
                         calendar: Calendar = .current) -> GroupSnapshot {
        let sortedMembers = members.sorted { ($0.displayName, $0.id) < ($1.displayName, $1.id) }
        let memberIDs = sortedMembers.map(\.id)
        let ids = Set(memberIDs)
        let settled = settleRacedAcceptances(proposals, memberIDs: memberIDs, signatures: signatures,
                                             acceptedAt: proposalAcceptedAt, calendar: calendar)
        // Who had to accept is only known once the members and the signatures are.
        let confirmed = loaded.contains(.bet) && knowsMembers
            ? Proposals.confirmed(settled, members: sortedMembers, signatures: signatures) : settled
        var snap = GroupSnapshot(
            group: group(id: groupID, fields: groupFields, memberIDs: memberIDs),
            members: sortedMembers,
            summaries: summaries.filter { ids.contains($0.memberID) },
            posts: posts.filter { ids.contains($0.memberID) }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) },
            reactions: reactions.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) },
            comments: comments.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) },
            cancellations: cancellations.sorted { ($0.postedAt, $0.id) < ($1.postedAt, $1.id) },
            proposals: confirmed.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) },
            signatures: signatures.sorted { ($0.signedAt, $0.memberID) < ($1.signedAt, $1.memberID) },
            loaded: loaded, summariesSince: summariesSince, knowsMembers: knowsMembers, heardUntil: heardUntil)
        snap.normalise()
        return snap
    }
}

/// Which of my summaries still need writing. Home recomputes on every appearance; without this
/// every visit would rewrite every session and eat the free tier's 20 000 writes a day.
struct PublishLedger: Codable, Equatable {
    /// Summary key → the version last written.
    private(set) var written: [String: SessionSummary] = [:]

    /// `weekStart`: this Monday. Photo ids that older builds sent for classes before it are left as they
    /// are (`CrewFanout.canStay`), so an update doesn't write a whole term again.
    func changed(_ summaries: [SessionSummary], weekStart: Date) -> [SessionSummary] {
        summaries.filter { new in
            guard let sent = written[new.key] else { return true }
            return sent != new && !CrewFanout.canStay(sent, insteadOf: new, weekStart: weekStart)
        }
    }

    mutating func record(_ summaries: [SessionSummary]) {
        for s in summaries { written[s.key] = s }
    }

    /// Occurrence ids of "Not on this week" summaries I sent that aren't among `mine` any more: the
    /// mark was undone (or moved, after a timetable edit) before the class had a result of its own.
    /// Only those are ever withdrawn; other summaries stay once sent.
    func undoneNotOn(mine: [SessionSummary]) -> [String] {
        let current = Set(mine.map(\.key))
        return written.values.filter { $0.notOnThisWeek && !current.contains($0.key) }.map(\.id).sorted()
    }

    /// A rejected write: forget it so the next publish tries again.
    mutating func forget(key: String) { written[key] = nil }
}

/// Which shared photos this phone has deleted from a Crew because their week is long over (`PhotoCleanup`).
struct PhotoCleanupState: Codable, Equatable {
    /// My own, by their id there.
    var done: Set<String> = []
    /// When this phone last looked for photos somebody left behind.
    var lookedAt: Date?
}

/// I left this Crew, or was removed from it, and want my things there deleted (`CrewLeaving`).
struct CrewExit: Codable, Equatable {
    var groupID: String
    var memberID: String
    var inviteCode: String
    var leftAt: Date
}

/// Somebody took me out of this Crew and I haven't been told yet.
struct CrewRemoval: Codable, Equatable {
    var groupName: String
    /// What to delete if I want my things there gone.
    var exit: CrewExit
}

/// One Crew this phone is in. The pre-Crews name; same fields and JSON (`ClassSync.CrewMembership`).
typealias CircleMembership = CrewMembership

/// Saved Crew settings (UserDefaults). The Firebase uid is not stored here: Firebase Auth keeps it.
///
/// Before several Crews a phone was in one circle, kept under `circle.membership`. That key is
/// left as it is (never rewritten or removed): `crews` starts from it the first time
/// (`CrewList.migrating`), and it still says which Crew photos shared before the update went to
/// (`legacyGroupID`).
struct CircleStore {
    static let membershipKey = "circle.membership"
    static let crewsKey = "crews.list"
    static let crewStartKey = "crews.starting"
    static let photoCrewChoiceKey = "crews.lastPhotoChoice"
    static let wornBadgesKey = "crews.wornBadges"
    static let displayNameKey = "circle.displayName"
    static let ledgerKeyPrefix = "circle.publishLedger."
    static let pendingKeyPrefix = "sync.pendingWrites.v1."
    static let dueKeyPrefix = "sync.dueClasses.v1."
    static let cleanupKeyPrefix = "sync.photoCleanup.v1."
    static let membersKeyPrefix = "sync.membersSeen.v1."
    static let heardKeyPrefix = "sync.heardAt.v1."
    static let exitsKey = "crews.leaving"
    static let removedKey = "crews.removedFrom"

    var defaults: UserDefaults = .standard

    /// My Crews and the one shown. Until first saved, the old single circle (if any). A damaged list is set
    /// aside before the next save replaces it (`SavedJSON`).
    var crews: CrewList {
        get {
            SavedJSON.read(CrewList.self, key: Self.crewsKey, from: defaults) ?? CrewList.migrating(legacy: membership)
        }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.crewsKey) }
        }
    }

    /// A Crew being made that the server hasn't confirmed (`CircleService.create`); nil: none.
    var crewStart: CrewStart? {
        get { SavedJSON.read(CrewStart.self, key: Self.crewStartKey, from: defaults) }
        nonmutating set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Self.crewStartKey)
            } else {
                defaults.removeObject(forKey: Self.crewStartKey)
            }
        }
    }

    /// The Crew the phone was in before several Crews (nil: none).
    var legacyGroupID: String? { membership?.groupID }

    /// The Crews picked for the last photo (`PhotoCrewChoice.remembered`); nil = all Crews.
    var lastPhotoCrews: [String]? {
        get { defaults.stringArray(forKey: Self.photoCrewChoiceKey) }
        nonmutating set {
            if let newValue { defaults.set(newValue, forKey: Self.photoCrewChoiceKey) }
            else { defaults.removeObject(forKey: Self.photoCrewChoiceKey) }
        }
    }

    /// The badges I chose to wear, the same in every Crew (stage 8); nil = never chosen on this phone.
    var wornBadges: [BadgeKind]? {
        get { defaults.stringArray(forKey: Self.wornBadgesKey).map { WornBadges.kinds(from: $0) } }
        nonmutating set {
            if let newValue { defaults.set(newValue.map(\.rawValue), forKey: Self.wornBadgesKey) }
            else { defaults.removeObject(forKey: Self.wornBadgesKey) }
        }
    }

    /// The old single circle (`circle.membership`). Read for the migration; only tests write it.
    var membership: CircleMembership? {
        get { SavedJSON.read(CircleMembership.self, key: Self.membershipKey, from: defaults) }
        nonmutating set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Self.membershipKey)
            } else {
                defaults.removeObject(forKey: Self.membershipKey)
            }
        }
    }

    var displayName: String {
        get { defaults.string(forKey: Self.displayNameKey) ?? "" }
        nonmutating set { defaults.set(newValue, forKey: Self.displayNameKey) }
    }

    func ledger(groupID: String, memberID: String) -> PublishLedger {
        guard let data = defaults.data(forKey: Self.ledgerKeyPrefix + groupID + "." + memberID),
              let ledger = try? JSONDecoder().decode(PublishLedger.self, from: data) else { return PublishLedger() }
        return ledger
    }

    func saveLedger(_ ledger: PublishLedger, groupID: String, memberID: String) {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        defaults.set(data, forKey: Self.ledgerKeyPrefix + groupID + "." + memberID)
    }

    func clearLedger(groupID: String, memberID: String) {
        defaults.removeObject(forKey: Self.ledgerKeyPrefix + groupID + "." + memberID)
    }

    /// What a Crew last got from me (`FirebaseSync.shareDue`). Nil: nothing yet, or not from this installation.
    func due(groupID: String, memberID: String) -> DueClasses? {
        SavedJSON.read(DueClasses.self, key: Self.dueKeyPrefix + groupID + "." + memberID, from: defaults)
    }

    func saveDue(_ due: DueClasses?, groupID: String, memberID: String) {
        let key = Self.dueKeyPrefix + groupID + "." + memberID
        if let due, let data = try? JSONEncoder().encode(due) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    func cleanup(groupID: String, memberID: String) -> PhotoCleanupState {
        SavedJSON.read(PhotoCleanupState.self, key: Self.cleanupKeyPrefix + groupID + "." + memberID, from: defaults) ?? .init()
    }

    func saveCleanup(_ state: PhotoCleanupState, groupID: String, memberID: String) {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.cleanupKeyPrefix + groupID + "." + memberID) }
    }

    /// Whether the server ever gave this phone the list of who is in the Crew.
    func hasSeenMembers(groupID: String) -> Bool { defaults.bool(forKey: Self.membersKeyPrefix + groupID) }
    /// When the server last confirmed a Crew's members and classes to this phone.
    func heardAt(groupID: String) -> Date? {
        (defaults.object(forKey: Self.heardKeyPrefix + groupID) as? Double).map(Date.init(timeIntervalSince1970:))
    }
    func heard(groupID: String, at now: Date) { defaults.set(now.timeIntervalSince1970, forKey: Self.heardKeyPrefix + groupID) }
    func sawMembers(groupID: String) { defaults.set(true, forKey: Self.membersKeyPrefix + groupID) }

    /// Forgets all this phone kept about what a Crew has of mine.
    func clear(groupID: String, memberID: String) {
        clearLedger(groupID: groupID, memberID: memberID)
        savePending(PendingWrites(), groupID: groupID, memberID: memberID)
        saveDue(nil, groupID: groupID, memberID: memberID)
        defaults.removeObject(forKey: Self.cleanupKeyPrefix + groupID + "." + memberID)
        defaults.removeObject(forKey: Self.membersKeyPrefix + groupID)
        defaults.removeObject(forKey: Self.heardKeyPrefix + groupID)
    }

    /// The Crews I left where my things are still being deleted (`CrewExit`).
    var exits: [CrewExit] {
        get { SavedJSON.read([CrewExit].self, key: Self.exitsKey, from: defaults) ?? [] }
        nonmutating set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.exitsKey) }
            else if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.exitsKey) }
        }
    }

    /// Crews I was removed from, until I've been told.
    var removedFrom: [CrewRemoval] {
        get { SavedJSON.read([CrewRemoval].self, key: Self.removedKey, from: defaults) ?? [] }
        nonmutating set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.removedKey) }
            else if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.removedKey) }
        }
    }

    /// The writes a Crew's server hasn't answered yet (`PendingWrites`). No key: none.
    func pending(groupID: String, memberID: String) -> PendingWrites {
        SavedJSON.read(PendingWrites.self, key: Self.pendingKeyPrefix + groupID + "." + memberID, from: defaults) ?? PendingWrites()
    }

    func savePending(_ pending: PendingWrites, groupID: String, memberID: String) {
        let key = Self.pendingKeyPrefix + groupID + "." + memberID
        if pending.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(pending) {
            defaults.set(data, forKey: key)
        }
    }
}
