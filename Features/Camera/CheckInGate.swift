import Foundation

/// Decides whether the in-app camera may take a check-in photo right now.
///
/// Pure: it only looks at the schedule, the visit records and the clock, so it is unit-tested on CI
/// (`Tests/ClassTrackerTests/CheckInGateTests.swift`). Screens use `CheckInStatus.current(...)`, which
/// feeds it the live schedule and records.
///
/// Open when a class is on now (camera window: 5 min before start to 5 min after end; if the caller
/// asked for a specific occurrence, it must be that one) and EITHER:
/// - you tapped "I'm here" on that class's backup reminder (owner's rule: the tap opens the camera,
///   even before the tracker has logged an arrival), OR
/// - the tracker logged an arrival, has not confirmed you left (and has no pending "outside" reading
///   after the last inside one), and the last inside reading is recent (`freshness`).
enum CheckInGate {
    /// How old the last inside reading may be. The engine samples every 5 minutes in class, and the
    /// camera screen asks for a fresh fix whenever this is the only reason for refusing.
    static let freshness: TimeInterval = 10 * 60
    /// Camera window around the class (owner's rule): 5 minutes before start to 5 minutes after end.
    static let opensBefore: TimeInterval = 5 * 60
    static let closesAfter: TimeInterval = 5 * 60

    static func isInCameraWindow(_ occ: ClassOccurrence, now: Date) -> Bool {
        occ.start.addingTimeInterval(-opensBefore) <= now && now <= occ.end.addingTimeInterval(closesAfter)
    }

    enum Refusal: String, Equatable, CaseIterable {
        case noClassNow
        case notThisClass
        case arrivalNotLogged
        case leftClass
        case notInside
        case staleLocation

        /// Short reason, for the button caption and the camera screen title.
        var message: String {
            switch self {
            case .noClassNow: return "No class right now"
            case .notThisClass: return "This class isn't on right now"
            case .arrivalNotLogged: return "Arrival not logged yet"
            case .leftClass: return "You've left the class area"
            case .notInside: return "You're outside the class area"
            case .staleLocation: return "Checking your location…"
            }
        }

        /// One line of explanation under the message.
        var detail: String {
            switch self {
            case .noClassNow: return "Check-in photos work only during a class, from 5 minutes before it starts to 5 minutes after it ends."
            case .notThisClass: return "Photos can only be taken for the class that's on now."
            case .arrivalNotLogged: return "The camera opens once Class Tracker has seen you arrive at the class building, or when you tap \"I'm here\" on the class reminder."
            case .leftClass: return "Go back into the class area to take a photo."
            case .notInside: return "Your last location reading was outside the class area."
            case .staleLocation: return "Waiting for a fresh location reading inside the class area."
            }
        }
    }

    enum Result: Equatable {
        case open(ClassOccurrence)
        case refused(Refusal)

        var isOpen: Bool { if case .open = self { return true } else { return false } }
        var occurrence: ClassOccurrence? { if case .open(let occ) = self { return occ } else { return nil } }
        var refusal: Refusal? { if case .refused(let r) = self { return r } else { return nil } }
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
        // Overlapping classes: prefer the one you were seen arriving at.
        let results = current.map { evaluate(occurrence: $0, record: records[$0.id], now: now) }
        return results.first(where: \.isOpen) ?? results.first(where: { $0.refusal != .arrivalNotLogged }) ?? results[0]
    }

    /// Checks one occurrence against its visit record.
    static func evaluate(occurrence occ: ClassOccurrence, record: VisitRecord?, now: Date) -> Result {
        guard isInCameraWindow(occ, now: now) else { return .refused(.noClassNow) }
        // "I'm here" tapped on this class's reminder: the camera opens even without a logged arrival.
        if record?.checkInTappedAt != nil, record?.arrival == nil { return .open(occ) }
        guard let record, record.arrival != nil else { return .refused(.arrivalNotLogged) }
        if record.leftAt != nil { return .refused(.leftClass) }
        if let out = record.outsideSince, out >= (record.lastInside ?? .distantPast) { return .refused(.notInside) }
        guard let last = record.lastInside, now.timeIntervalSince(last) <= freshness else {
            return .refused(.staleLocation)
        }
        return .open(occ)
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
