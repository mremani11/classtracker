import EventKit
import Foundation
import ClassDomain

/// The calendars on this iPhone through EventKit: Apple's own, and any Google or Outlook account added in
/// iOS Settings. Events are read when the user asks and turned into plain values for
/// `CalendarRepetition`; nothing is changed in the calendar, kept or sent anywhere.
///
/// `EKEventStore` may be used from any thread. Reading events can take a while (a year of a busy
/// calendar), so that happens off the main thread.
final class CalendarReader: @unchecked Sendable {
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
        Diag.log("ask: before=\(EKEventStore.authorizationStatus(for: .event).rawValue)")
        if Self.access == .notAsked {
            do {
                let granted = try await store.requestFullAccessToEvents()
                Diag.log("answer: granted=\(granted)")
            } catch { Diag.log("answer: error=\(error)") }
        }
        let read = Self.access
        Diag.log("status right after=\(EKEventStore.authorizationStatus(for: .event).rawValue) read=\(read) cancelled=\(Task.isCancelled)")
        return read
    }

    /// Every calendar except birthdays, by account.
    func calendars() -> [Choice] {
        store.calendars(for: .event)
            .filter { $0.type != .birthday }
            .map { Choice(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "", colour: $0.cgColor) }
            .sorted { ($0.account.lowercased(), $0.title.lowercased()) < ($1.account.lowercased(), $1.title.lowercased()) }
    }

    /// What could be a class in these calendars.
    func candidates(in ids: Set<String>, range: DateInterval, calendar: Calendar) async -> [CalendarCandidate] {
        await Task.detached(priority: .userInitiated) { [self] in
            CalendarRepetition.candidates(events(in: ids, range: range, calendar: calendar), in: range, calendar: calendar)
        }.value
    }

    /// The events in these calendars, as plain values. With four weeks on both sides, for classes that were
    /// moved out of these dates.
    func events(in ids: Set<String>, range: DateInterval, calendar: Calendar) -> [CalendarEvent] {
        let calendars = store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return [] }   // nil would mean "all calendars"
        let start = calendar.date(byAdding: .day, value: -28, to: range.start) ?? range.start
        let end = calendar.date(byAdding: .day, value: 28, to: range.end) ?? range.end
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        var firsts: [String: Date] = [:]
        return store.events(matching: predicate).map { e in
            var plain = Self.plain(e)
            if plain.count != nil, let id = e.eventIdentifier {
                // By its identifier we get the first event of a series: from there, "5 times" is a day.
                if firsts[id] == nil { firsts[id] = store.event(withIdentifier: id)?.startDate }
                plain.seriesStart = firsts[id]
            }
            return plain
        }
    }

    private static func plain(_ e: EKEvent) -> CalendarEvent {
        let rule = e.recurrenceRules?.first
        let end = rule?.recurrenceEnd
        let count = end?.occurrenceCount ?? 0
        return CalendarEvent(title: e.title ?? "", location: e.location, start: e.startDate, end: e.endDate,
                             isAllDay: e.isAllDay, isCancelled: e.status == .canceled, isDetached: e.isDetached,
                             originalStart: e.isDetached ? e.occurrenceDate : nil,
                             rule: rule.map { Self.rule($0.frequency, interval: $0.interval) },
                             ruleWeekdays: rule.map(weekdays) ?? [], seriesEnd: end?.endDate, count: count > 0 ? count : nil)
    }

    private static func weekdays(_ rule: EKRecurrenceRule) -> Set<Int> {
        if rule.frequency == .daily && rule.interval == 1 { return Set(1...7) }
        return Set((rule.daysOfTheWeek ?? []).map { $0.dayOfTheWeek.rawValue })
    }

    static func rule(_ frequency: EKRecurrenceFrequency, interval: Int) -> CalendarEvent.Rule {
        switch frequency {
        case .weekly: return .weekly(interval)
        // Every day = every week on each of those days.
        case .daily where interval == 1: return .weekly(1)
        case .daily where interval % 7 == 0: return .weekly(interval / 7)
        default: return .other
        }
    }
}

enum Diag {
    static let start = Date()
    static let lock = NSLock()
    static func log(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        let line = String(format: "%.3f ", Date().timeIntervalSince(start)) + text + "\n"
        let url = URL(fileURLWithPath: "/tmp/tendance-calendar-diag.txt")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: url) }
    }
    static func watch() {
        let t = Thread {
            var last = -1
            while true {
                let s = EKEventStore.authorizationStatus(for: .event).rawValue
                if s != last { log("watcher: status=\(s)"); last = s }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        t.start()
    }
}
