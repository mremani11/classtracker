import Foundation
import ClassDomain

/// Decides whether the in-app camera may take a check-in photo right now, and (with the Location
/// setting on) whether location also confirms you're there.
///
/// Pure: it only looks at the schedule, the visit records and the clock, so it is unit-tested on CI
/// (`Tests/ClassTrackerTests/CheckInGateTests.swift`). Screens use `CheckInStatus.current(...)`, which
/// feeds it the live schedule and records.
///
/// **The camera opens whenever a class is on** (camera window: 5 min before start to 5 min after end,
/// `ClassDomain.Attendance.photoWindow`; if the caller asked for a specific occurrence, it must be that
/// one). Location never blocks it: with location off, denied, or no arrival seen yet, the photo alone
/// counts the class as attended (docs/PRODUCT.md, "How a class counts").
///
/// Location only decides the `LocationCheck` that comes with an open gate: `confirmed` when the
/// tracker logged an arrival, hasn't confirmed you left (no pending "outside" reading after the last
/// inside one), and the last inside reading is recent (`freshness`). The photo gets the Verified ✓
/// seal either way: an in-class photo alone earns it. For a class location can't track (no place) there
/// is no check at all, so nothing is said about location.
enum CheckInGate {
    /// How old the last inside reading may be. The engine samples every 5 minutes in class, and the
    /// camera screen asks for a fresh fix whenever this is the only thing missing.
    static let freshness: TimeInterval = 10 * 60
    /// Camera window around the class (owner's rule): 5 minutes before start to 5 minutes after end.
    static let opensBefore: TimeInterval = Attendance.photoWindowBefore
    static let closesAfter: TimeInterval = Attendance.photoWindowAfter

    static func isInCameraWindow(_ occ: ClassOccurrence, now: Date) -> Bool {
        Attendance.isInPhotoWindow(now, scheduledStart: occ.start, scheduledEnd: occ.end)
    }

    /// Why the camera is closed. For a class asked for by its id only time can close it.
    enum Refusal: String, Equatable, CaseIterable {
        case noClassNow
        case notThisClass
        /// Every class on now has its photo: nothing left to snap.
        case photoTaken

        /// Short reason, for the button caption and the camera screen title.
        var message: String {
            switch self {
            case .noClassNow: return "No class right now"
            case .notThisClass: return "This class isn't on right now"
            case .photoTaken: return "You have your photo"
            }
        }

        /// One line of explanation under the message.
        var detail: String {
            switch self {
            case .noClassNow: return "Check-in photos work only during a class, from 5 minutes before it starts to 5 minutes after it ends."
            case .notThisClass: return "Photos can only be taken for the class that's on now."
            case .photoTaken: return "This class already counts as going."
            }
        }
    }

    /// What location says while the camera is open. Never a reason to refuse.
    enum LocationCheck: String, Equatable, CaseIterable {
        /// Location confirms you're there.
        case confirmed
        /// No arrival logged (location off or denied, or not there yet).
        case arrivalNotLogged
        case leftClass
        case notInside
        /// Inside, but the last reading is old: the camera screen asks for a fresh one.
        case staleLocation

        var isConfirmed: Bool { self == .confirmed }

        /// One line under the shutter.
        var message: String {
            switch self {
            case .confirmed: return "Location confirms you're here."
            case .arrivalNotLogged: return "Location hasn't seen you arrive. Your photo still counts the class."
            case .leftClass: return "Location saw you leave. Your photo still counts the class."
            case .notInside: return "Location says you're outside the class area. Your photo still counts the class."
            case .staleLocation: return "Checking your location…"
            }
        }
    }

    enum Result: Equatable {
        /// `location` is nil when location has no say: the class has no place it knows.
        case open(ClassOccurrence, location: LocationCheck?)
        case refused(Refusal)

        var isOpen: Bool { if case .open = self { return true } else { return false } }
        var occurrence: ClassOccurrence? { if case .open(let occ, _) = self { return occ } else { return nil } }
        var refusal: Refusal? { if case .refused(let r) = self { return r } else { return nil } }
        var location: LocationCheck? { if case .open(_, let l) = self { return l } else { return nil } }
    }

    /// The class (or classes) on now, inside the camera window. Classes crossing midnight are not supported
    /// (the schedule has none: start and end are minutes of one day).
    static func currentOccurrences(schedule: Schedule, now: Date, calendar: Calendar) -> [ClassOccurrence] {
        schedule.occurrences(on: now, calendar: calendar).filter { isInCameraWindow($0, now: now) }
    }

    /// Finds the occurrence and checks it. `occurrenceID == nil` means "the class to snap now": one that's
    /// on and not in `photographed` (the Snap button). A class asked for by its id stays open with a photo:
    /// that's the camera itself, where the selfie or another try may still be to come.
    static func evaluate(occurrenceID: String?, schedule: Schedule, records: [String: VisitRecord],
                         photographed: Set<String> = [],
                         now: Date, calendar: Calendar) -> Result {
        let current = currentOccurrences(schedule: schedule, now: now, calendar: calendar)
        guard !current.isEmpty else {
            if occurrenceID != nil { return .refused(.notThisClass) }
            return .refused(.noClassNow)
        }
        if let occurrenceID {
            guard let occ = current.first(where: { $0.id == occurrenceID }) else { return .refused(.notThisClass) }
            return evaluate(occurrence: occ, record: records[occ.id], now: now, trackable: schedule.canTrack(occ))
        }
        // Overlapping classes: prefer the one location confirms, then one you were seen arriving at.
        let unsnapped = current.filter { !photographed.contains($0.id) }
        guard !unsnapped.isEmpty else { return .refused(.photoTaken) }
        let results = unsnapped.map {
            evaluate(occurrence: $0, record: records[$0.id], now: now, trackable: schedule.canTrack($0))
        }
        return results.first(where: { $0.location == .confirmed })
            ?? results.first(where: { $0.location != nil && $0.location != .arrivalNotLogged })
            ?? results[0]
    }

    /// Checks one occurrence against its visit record. `trackable`: location can say something about it
    /// (`Schedule.canTrack`).
    static func evaluate(occurrence occ: ClassOccurrence, record: VisitRecord?, now: Date,
                         trackable: Bool = true) -> Result {
        guard isInCameraWindow(occ, now: now) else { return .refused(.noClassNow) }
        return .open(occ, location: trackable ? locationCheck(record: record, now: now) : nil)
    }

    /// What location says about being in this class right now.
    static func locationCheck(record: VisitRecord?, now: Date) -> LocationCheck {
        guard let record, record.arrival != nil else { return .arrivalNotLogged }
        if record.leftAt != nil { return .leftClass }
        if let out = record.outsideSince, out >= (record.lastInside ?? .distantPast) { return .notInside }
        guard let last = record.lastInside, now.timeIntervalSince(last) <= freshness else { return .staleLocation }
        return .confirmed
    }
}

/// Live gate for screens: reads the tracker's schedule and visit records (screens never touch CoreLocation).
@MainActor
enum CheckInStatus {
    /// Classes whose photo is being saved right now (`ClassPhotoSave`). It goes on when the camera is closed
    /// meanwhile, and the Snap button shouldn't come back for that moment.
    static var beingSaved: Set<String> = []

    /// Classes with a photo in my archive, posted or not, or on its way there. One that couldn't be saved
    /// doesn't count. Deleting one from my Crews leaves it there.
    static func photographed(in store: PhotoStore = .shared) -> Set<String> {
        store.savedOccurrenceIDs.union(beingSaved)
    }

    /// No id: the class to snap now, so none once it has its photo.
    static func current(occurrenceID: String? = nil, now: Date = .now) -> CheckInGate.Result {
        CheckInGate.evaluate(occurrenceID: occurrenceID, schedule: TrackingEngine.shared.schedule,
                             records: VisitStore.all(), photographed: photographed(), now: now, calendar: .current)
    }
}

/// Notices classes ending while the app is open, so they get their result then and not the next time the app
/// comes to the front. The tabs only notice while the Snap button is there, and it goes once a class has its
/// photo. It goes by the clock, so nothing depends on when a photo was taken.
@MainActor
final class ClassEndWatcher {
    private var last: Date

    init(since: Date = .now) { last = since }

    /// Call it every few seconds. True when a class got its result: what is on screen has to be worked out again.
    func check(now: Date = .now, calendar: Calendar = .current) -> Bool {
        let before = last
        last = now
        guard before < now else { return false }
        let schedule = TrackingEngine.shared.schedule
        // From the day before: the camera of a class that ends just before midnight closes after it.
        let days = Backfill.daysToWalk(lastRun: before, now: now, calendar: calendar, maxDays: ResultBackfill.maxDays)
        let hasEnded = schedule.occurrences(from: days.first, days: days.count, calendar: calendar).contains {
            // As `Backfill` sees it: due from the moment the camera closes.
            let end = Attendance.photoWindow(scheduledStart: $0.start, scheduledEnd: $0.end).end
            return end > before && end <= now
        }
        return hasEnded && ResultBackfill.run(now: now, calendar: calendar) > 0
    }
}
