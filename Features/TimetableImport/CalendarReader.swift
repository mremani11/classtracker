import EventKit
import ClassDomain

/// The calendars on this iPhone through EventKit: Apple's own, and any Google or Outlook account added in
/// iOS Settings. Events are read when the user asks and turned into plain values for
/// `CalendarRepetition`; nothing is changed in the calendar, kept or sent anywhere.
@MainActor
final class CalendarReader {
    struct Choice: Identifiable {
        var id: String
        var title: String
        /// "iCloud", "Gmail"…
        var account: String
        var colour: CGColor?
    }

    enum Access { case notAsked, allowed, refused }

    private let store = EKEventStore()

    static var access: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .allowed
        case .notDetermined: return .notAsked
        // Write-only can't read events: the same fix, in Settings.
        default: return .refused
        }
    }

    /// Asks once; iOS shows its own question (`NSCalendarsFullAccessUsageDescription`).
    func requestAccess() async -> Access {
        if Self.access == .notAsked { _ = try? await store.requestFullAccessToEvents() }
        return Self.access
    }

    /// Every calendar except birthdays, by account.
    func calendars() -> [Choice] {
        store.calendars(for: .event)
            .filter { $0.type != .birthday }
            .map { Choice(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "", colour: $0.cgColor) }
            .sorted { ($0.account.lowercased(), $0.title.lowercased()) < ($1.account.lowercased(), $1.title.lowercased()) }
    }

    /// The events in these calendars, as plain values.
    func events(in ids: Set<String>, range: DateInterval) -> [CalendarEvent] {
        let calendars = store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return [] }   // nil would mean "all calendars"
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: calendars)
        return store.events(matching: predicate).map(Self.plain)
    }

    private static func plain(_ e: EKEvent) -> CalendarEvent {
        let rule = e.recurrenceRules?.first
        let end = rule?.recurrenceEnd
        return CalendarEvent(title: e.title ?? "", location: e.location, start: e.startDate, end: e.endDate,
                             isAllDay: e.isAllDay, isCancelled: e.status == .canceled, isDetached: e.isDetached,
                             rule: rule.map { Self.rule($0.frequency, interval: $0.interval) },
                             seriesEnd: end?.endDate, endsAfterCount: (end?.occurrenceCount ?? 0) > 0)
    }

    nonisolated static func rule(_ frequency: EKRecurrenceFrequency, interval: Int) -> CalendarEvent.Rule {
        switch frequency {
        case .weekly: return .weekly(interval)
        // Every day = every week on each of those days.
        case .daily where interval == 1: return .weekly(1)
        case .daily where interval % 7 == 0: return .weekly(interval / 7)
        default: return .other
        }
    }
}
