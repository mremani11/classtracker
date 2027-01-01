import Foundation
import ClassDomain

// Several Crews per person (stage 3). A Crew is one group (`FriendGroup`, one `SyncService`
// each). Rules here are pure so the app and `FakeSync` share them:
// - `CrewList`: which Crews this phone is in and which one the screens show.
// - `CrewFanout`: my attendance goes to every Crew; a photo only to the Crews I picked.
// - `PhotoCrewChoice`: the "which Crews get this photo" selection (default: all; the last
//   choice is remembered).

/// One Crew this phone has joined. Same fields (and JSON) as the app's old single
/// `CircleMembership`, so the stored circle decodes as a Crew.
public struct CrewMembership: Codable, Sendable, Hashable, Identifiable {
    public var groupID: String
    public var groupName: String
    public var inviteCode: String

    public var id: String { groupID }

    public init(groupID: String, groupName: String, inviteCode: String) {
        self.groupID = groupID
        self.groupName = groupName
        self.inviteCode = inviteCode
    }
}

public enum CrewError: Error, LocalizedError, Sendable, Hashable {
    /// Already in `limit` Crews: leave one first.
    case limitReached(Int)

    public var message: String {
        switch self {
        case .limitReached(let limit): return "You're in \(limit) Crews, the most there can be. Leave one first."
        }
    }

    public var errorDescription: String? { message }
}

/// The Crews this phone is in, in joining order, and the one the screens show.
public struct CrewList: Codable, Sendable, Hashable {
    /// Most Crews per person.
    public static let maxCrews = 10

    public private(set) var crews: [CrewMembership]
    /// The Crew Home, the feed and the bet show. Nil only when there are no Crews.
    public private(set) var selectedID: String?

    public init(crews: [CrewMembership] = [], selectedID: String? = nil) {
        self.crews = crews
        self.selectedID = selectedID.flatMap { id in crews.contains { $0.groupID == id } ? id : nil }
            ?? crews.first?.groupID
    }

    /// The list for a phone that was in one circle before several Crews existed: that circle,
    /// shown. Nil (never joined) gives an empty list.
    public static func migrating(legacy: CrewMembership?) -> CrewList {
        guard let legacy else { return CrewList() }
        return CrewList(crews: [legacy], selectedID: legacy.groupID)
    }

    public var selected: CrewMembership? { crews.first { $0.groupID == selectedID } }
    public var isFull: Bool { crews.count >= Self.maxCrews }
    public var groupIDs: [String] { crews.map(\.groupID) }

    public func crew(_ groupID: String) -> CrewMembership? { crews.first { $0.groupID == groupID } }

    /// The Crew of mine that goes by this name, however it's written ("lab rats"); of several the newest.
    /// `besides`: a Crew that doesn't count.
    public func named(_ name: String, besides groupID: String? = nil) -> CrewMembership? {
        crews.last { $0.groupID != groupID && $0.groupName.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Adds a Crew (or updates one I'm already in) and shows it.
    public mutating func add(_ crew: CrewMembership) throws {
        if let i = crews.firstIndex(where: { $0.groupID == crew.groupID }) {
            crews[i] = crew
        } else {
            guard !isFull else { throw CrewError.limitReached(Self.maxCrews) }
            crews.append(crew)
        }
        selectedID = crew.groupID
    }

    /// Forgets a Crew. If it was shown, the first remaining one is shown instead.
    public mutating func remove(_ groupID: String) {
        crews.removeAll { $0.groupID == groupID }
        if selectedID == groupID || selected == nil { selectedID = crews.first?.groupID }
    }

    /// Shows another Crew. Unknown ids are ignored.
    public mutating func select(_ groupID: String) {
        guard crews.contains(where: { $0.groupID == groupID }) else { return }
        selectedID = groupID
    }

    public mutating func rename(_ groupID: String, to name: String) {
        guard let i = crews.firstIndex(where: { $0.groupID == groupID }) else { return }
        crews[i].groupName = name
    }

    /// The Crew's invite code changed.
    public mutating func setCode(_ groupID: String, to code: String) {
        guard let i = crews.firstIndex(where: { $0.groupID == groupID }) else { return }
        crews[i].inviteCode = code
    }
}

/// What each Crew gets of my sessions.
public enum CrewFanout {
    /// How far ahead a class that's off is sent.
    public static let daysAhead = 14

    /// My summaries that are due. A break can take months of classes off, and everybody in the Crew would read
    /// all of them at every start, for weeks nobody looks at yet. So a class that's off is sent once it's less than
    /// `daysAhead` away; the app sends more each time it's opened.
    public static func due(_ mine: [SessionSummary], at now: Date) -> [SessionSummary] {
        let until = now.addingTimeInterval(Double(daysAhead) * 86_400)
        return mine.filter { !$0.notOnThisWeek || $0.scheduledStart < until }
    }

    /// My summaries without the test classes: a Crew never gets those. One it already has as a class that counts
    /// (`known`: what it was sent last, by `SessionSummary.key`) goes there once more, marked as a test, so that it
    /// stops counting.
    public static func withoutTests(_ mine: [SessionSummary], known: [String: SessionSummary]) -> [SessionSummary] {
        mine.filter { s in !s.isTest || known[s.key].map { !$0.isTest } == true }
    }

    /// One of my summaries as a Crew sees it. `photoVisible`: the class photo was sent to this
    /// Crew. Otherwise the Crew gets no photo id at all, only the fact that there is a photo
    /// (`classPhotoTaken`), which counts the same (attended, Verified).
    ///
    /// The result is canonical: `photoID` and `classPhotoTaken` are never both set, so the
    /// Firestore mapping writes `hasClassPhoto` only where there is no photo id (docs/firebase.md).
    public static func summary(_ s: SessionSummary, photoVisible: Bool) -> SessionSummary {
        var out = s
        if photoVisible, s.photoID != nil {
            out.classPhotoTaken = false
        } else if s.hasClassPhoto {
            out.photoID = nil
            out.classPhotoTaken = true
        }
        return out
    }

    /// My summaries for one Crew, with the photo's id there instead of my archive's, so the Crew can find
    /// it. `photos`: the photos that Crew has. A class whose own photo isn't among them gets the Crew's
    /// earliest photo of that class, or only the fact that there is one.
    public static func summaries(_ mine: [SessionSummary], photos: [CrewPhoto]) -> [SessionSummary] {
        let own = Dictionary(photos.map { ($0.archiveID, $0) }, uniquingKeysWith: { a, _ in a })
        let bySession = Dictionary(grouping: photos, by: \.sessionID)
        return mine.map { s in
            guard let photoID = s.photoID else { return s }
            let earliest = bySession[s.id]?.min { ($0.takenAt, $0.sharedID) < ($1.takenAt, $1.sharedID) }
            guard let photo = own[photoID] ?? earliest else { return summary(s, photoVisible: false) }
            var out = s
            out.photoID = photo.sharedID
            return summary(out, photoVisible: true)
        }
    }

    /// Whether `written`, which a Crew has, is good enough and `new` needn't be sent. Older builds sent my
    /// archive's photo ids. Correcting them all after an update would rewrite a whole term in every Crew,
    /// and friends' photos are only shown for this week. So a class from before `weekStart` stays when only
    /// its photo is said differently; it counts the same. An id the Crew does have (`{memberID}_…`) is
    /// corrected at any age: it changes when the server refused that photo.
    ///
    /// A class location counted also stays when all I have left is a note, or the photo the Crew knows already: the
    /// phone lost its result (`LostResults`), and sending this would take the hours away.
    public static func canStay(_ written: SessionSummary, insteadOf new: SessionSummary, weekStart: Date) -> Bool {
        if written.status != .unverified, written.scoringState(at: new.scheduledEnd) == .counted(attended: true),
           new.status == .unverified, new.isResolved, new.minutesPresent == 0,
           !new.hasClassPhoto || (written.hasClassPhoto && written.photoID == new.photoID), !new.isCancelled, !new.notOnThisWeek { return true }
        guard new.scheduledStart < weekStart, written.hasClassPhoto, new.hasClassPhoto,
              written.photoID?.hasPrefix("\(written.memberID)_") != true else { return false }
        var same = written
        same.photoID = new.photoID
        same.classPhotoTaken = new.classPhotoTaken
        return same == new
    }
}

/// A photo from my archive that one Crew has.
public struct CrewPhoto: Sendable, Hashable {
    /// Its id in my archive, as in my own summaries.
    public var archiveID: String
    /// The class it was taken in (`SessionSummary.id`).
    public var sessionID: String
    public var takenAt: Date
    /// Its id in that Crew (`publishPhoto`).
    public var sharedID: String

    public init(archiveID: String, sessionID: String, takenAt: Date, sharedID: String) {
        self.archiveID = archiveID
        self.sessionID = sessionID
        self.takenAt = takenAt
        self.sharedID = sharedID
    }
}

/// Which of my Crews get a photo: a tick per Crew plus "All crews" (default). The stage 5
/// chooser reuses it. `remembered` is what to store for next time: nil = all Crews (so a Crew
/// joined later is included too).
public struct PhotoCrewChoice: Sendable, Hashable {
    public private(set) var crewIDs: [String]
    private var picked: Set<String>

    /// - Parameter remembered: the last choice (`remembered` of a previous choice). Crews no
    ///   longer in `crewIDs` are dropped; if nothing is left, all Crews are picked.
    public init(crewIDs: [String], remembered: [String]?) {
        self.crewIDs = crewIDs
        let kept = Set(remembered ?? crewIDs).intersection(crewIDs)
        picked = kept.isEmpty ? Set(crewIDs) : kept
    }

    /// The picked Crews, in `crewIDs` order.
    public var chosen: [String] { crewIDs.filter(picked.contains) }
    public var isAll: Bool { !crewIDs.isEmpty && picked.isSuperset(of: crewIDs) }
    public var canPost: Bool { !picked.isEmpty }
    public var remembered: [String]? { isAll ? nil : chosen }

    public func isPicked(_ groupID: String) -> Bool { picked.contains(groupID) }

    public mutating func toggle(_ groupID: String) {
        guard crewIDs.contains(groupID) else { return }
        if picked.contains(groupID) { picked.remove(groupID) } else { picked.insert(groupID) }
    }

    public mutating func setAll(_ on: Bool) {
        picked = on ? Set(crewIDs) : []
    }
}
