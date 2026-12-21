import Foundation
import ClassDomain

/// Decides whether the in-app camera may take a check-in photo right now, and whether location
/// also confirms you're there (the Verified ✓ seal).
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
/// inside one), and the last inside reading is recent (`freshness`). Then the photo also gets the seal.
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

    /// Why the camera is closed. Only time can close it.
    enum Refusal: String, Equatable, CaseIterable {
        case noClassNow
        case notThisClass

        /// Short reason, for the button caption and the camera screen title.
        var message: String {
            switch self {
            case .noClassNow: return "No class right now"
            case .notThisClass: return "This class isn't on right now"
            }
        }

        /// One line of explanation under the message.
        var detail: String {
            switch self {
            case .noClassNow: return "Check-in photos work only during a class, from 5 minutes before it starts to 5 minutes after it ends."
            case .notThisClass: return "Photos can only be taken for the class that's on now."
            }
        }
    }

    /// What location says while the camera is open. Never a reason to refuse.
    enum LocationCheck: String, Equatable, CaseIterable {
        /// Location confirms you're there: the photo will carry the Verified ✓ seal.
        case confirmed
        /// No arrival logged (location off or denied, not there yet, or only "I'm here" tapped).
        case arrivalNotLogged
        case leftClass
        case notInside
        /// Inside, but the last reading is old: the camera screen asks for a fresh one.
        case staleLocation

        var isConfirmed: Bool { self == .confirmed }

        /// One line under the shutter.
        var message: String {
            switch self {
            case .confirmed: return "Location confirms you're here. Your photo gets the Verified ✓ seal."
            case .arrivalNotLogged: return "Location hasn't seen you arrive. Your photo still counts the class."
            case .leftClass: return "Location saw you leave. Your photo still counts the class."
            case .notInside: return "Location says you're outside the class area. Your photo still counts the class."
            case .staleLocation: return "Checking your location…"
            }
        }
    }

    enum Result: Equatable {
        case open(ClassOccurrence, location: LocationCheck)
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

    /// Finds the occurrence and checks it. `occurrenceID == nil` means "whichever class is on now".
    static func evaluate(occurrenceID: String?, schedule: Schedule, records: [String: VisitRecord],
                         now: Date, calendar: Calendar) -> Result {
        let current = currentOccurrences(schedule: schedule, now: now, calendar: calendar)
        guard !current.isEmpty else {
            if occurrenceID != nil { return .refused(.notThisClass) }
            return .refused(.noClassNow)
        }
        if let occurrenceID {
            guard let occ = current.first(where: { $0.id == occurrenceID }) else { return .refused(.notThisClass) }
            return evaluate(occurrence: occ, record: records[occ.id], now: now)
        }
        // Overlapping classes: prefer the one location confirms, then one you were seen arriving at.
        let results = current.map { evaluate(occurrence: $0, record: records[$0.id], now: now) }
        return results.first(where: { $0.location == .confirmed })
            ?? results.first(where: { $0.location != .arrivalNotLogged })
            ?? results[0]
    }

    /// Checks one occurrence against its visit record.
    static func evaluate(occurrence occ: ClassOccurrence, record: VisitRecord?, now: Date) -> Result {
        guard isInCameraWindow(occ, now: now) else { return .refused(.noClassNow) }
        return .open(occ, location: locationCheck(record: record, now: now))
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
    static func current(occurrenceID: String? = nil, now: Date = .now) -> CheckInGate.Result {
        CheckInGate.evaluate(occurrenceID: occurrenceID, schedule: TrackingEngine.shared.schedule,
                             records: VisitStore.all(), now: now, calendar: .current)
    }
}
