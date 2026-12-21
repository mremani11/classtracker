import Foundation
import ClassDomain

/// Every time a photo was pinned to the profile. Kept forever (it is tiny), because unpinning
/// must not give that week's pin back.
struct PinEvent: Codable, Hashable {
    var photoID: String
    var at: Date
}

/// Profile pin cap: up to 3 NEW pins per Monday–Sunday week (local time, same week as scoring).
///
/// Interpretation (pure, unit-tested in `PinPolicyTests`):
/// - A pin uses one of the week's 3 slots when it is made. Pins never expire.
/// - Unpinning gives nothing back: the slot stays used until Monday 00:00.
/// - Re-pinning a photo you already pinned (and unpinned) in the same week is free, so undoing a
///   mis-tap does not burn a second slot. Each distinct photo pinned in a week costs one slot.
enum PinPolicy {
    static let weeklyLimit = 3

    enum Decision: Equatable {
        case allowed(costsSlot: Bool)
        case alreadyPinned
        case limitReached(nextWeekStarts: Date)
    }

    /// Monday 00:00 to the next Monday 00:00 in `calendar`'s time zone.
    static func week(containing date: Date, calendar: Calendar) -> DateInterval {
        Scoring.weekInterval(containing: date, calendar: calendar)
    }

    /// Distinct photos pinned during the week containing `now` (unpinned ones included).
    static func slotsUsed(_ events: [PinEvent], at now: Date, calendar: Calendar) -> Int {
        let w = week(containing: now, calendar: calendar)
        return Set(events.filter { w.start <= $0.at && $0.at < w.end }.map(\.photoID)).count
    }

    static func remaining(_ events: [PinEvent], at now: Date, calendar: Calendar) -> Int {
        max(0, weeklyLimit - slotsUsed(events, at: now, calendar: calendar))
    }

    static func canPin(photoID: String, isPinned: Bool, events: [PinEvent], at now: Date, calendar: Calendar) -> Decision {
        if isPinned { return .alreadyPinned }
        let w = week(containing: now, calendar: calendar)
        let thisWeek = events.filter { w.start <= $0.at && $0.at < w.end }
        if thisWeek.contains(where: { $0.photoID == photoID }) { return .allowed(costsSlot: false) }
        if Set(thisWeek.map(\.photoID)).count < weeklyLimit { return .allowed(costsSlot: true) }
        return .limitReached(nextWeekStarts: w.end)
    }
}
