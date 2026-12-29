import Foundation
import CoreLocation
import ClassDomain

/// A place the app watches: a classroom building, the gym, or a ring (campus, home).
struct WatchedPlace: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case building, gym, campusRing, homeRing }

    var id: String
    var name: String
    var kind: Kind
    var latitude: Double
    var longitude: Double
    /// Metres. Buildings default to 150, rings are larger (campus ~600).
    var radius: Double

    var center: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var regionIdentifier: String { "\(kind.rawValue):\(id)" }

    func distance(to location: CLLocation) -> CLLocationDistance {
        CLLocation(latitude: latitude, longitude: longitude).distance(from: location)
    }
}

/// One weekly meeting of a class, e.g. Bio 101 on Tuesdays 10:00 to 10:50 in the Science building.
/// `recurrence` (stage 7) narrows which weeks it meets: nil = every week (all meetings saved
/// before it existed), every two weeks, or only on exact dates.
struct ClassMeeting: Codable, Hashable, Identifiable {
    var id: String
    var className: String
    /// The place it is held in (`Schedule.places`), or `noPlaceID`: a class can do without one (imports
    /// don't have any). It then follows the photo path, also with location on.
    var placeID: String
    /// 1 = Sunday ... 7 = Saturday (Calendar.weekday).
    var weekday: Int
    /// The time on the clock, in minutes: 540 is 9:00, also on the day the clocks change (`ClassTime`).
    var startMinute: Int
    /// The same; 1440 or more is on the next day.
    var endMinute: Int
    var termStart: Date
    var termEnd: Date
    /// Test classes (home, library) never count toward a real bet.
    var isTest: Bool = false
    /// Which weeks (or days) it meets; nil = weekly. Optional so saved schedules decode unchanged.
    var recurrence: MeetingRecurrence? = nil

    /// The one value that means "no place". A stored string like any other, so saved timetables and
    /// schedules keep their format; no place ever has this id.
    static let noPlaceID = ""

    var hasPlace: Bool { placeID != Self.noPlaceID }

    /// True when this meeting has a session on `day` (weekday, term and recurrence).
    func meets(on day: Date, calendar: Calendar) -> Bool {
        let midnight = calendar.startOfDay(for: day)
        return calendar.component(.weekday, from: day) == weekday
            && midnight >= calendar.startOfDay(for: termStart) && midnight <= termEnd
            && MeetingRecurrence.resolved(recurrence).includes(midnight, calendar: calendar)
    }
}

/// A concrete class session: one meeting on one date.
struct ClassOccurrence: Hashable, Identifiable {
    var meeting: ClassMeeting
    var start: Date
    var end: Date

    var id: String { "\(meeting.id):\(Self.dayKey.string(from: start))" }

    /// Grace windows from the spec: 10 minutes before start, 5 after end.
    var watchStart: Date { start.addingTimeInterval(-10 * 60) }
    var watchEnd: Date { end.addingTimeInterval(5 * 60) }
    /// When location may start to be read for it (`TrackingEngine.approachWindow`); `watchEnd` is when it stops.
    var checkStart: Date { start.addingTimeInterval(-TrackingEngine.approachWindow) }
    var halfwayPoint: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }

    /// The day in an occurrence id (`meetingID:yyyyMMdd`), at midnight. Fake ids have the same form.
    static func day(ofID id: String) -> Date? {
        guard let colon = id.lastIndex(of: ":") else { return nil }
        return dayKey.date(from: String(id[id.index(after: colon)...]))
    }

    /// The same day without a time zone: where the phone was when the class was saved doesn't matter.
    static func calendarDay(ofID id: String) -> CalendarDay? {
        guard let colon = id.lastIndex(of: ":"), let n = Int(id[id.index(after: colon)...]), n >= 1_01_01 else { return nil }
        return CalendarDay(year: n / 10_000, month: n / 100 % 100, day: n % 100)
    }

    static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f
    }()
}

struct Schedule: Codable {
    var places: [WatchedPlace] = []
    var meetings: [ClassMeeting] = []
    /// Sessions marked "Not on this week" (stage 7). Optional so saved schedules decode unchanged;
    /// nil = none. Screens change it through `NotOnThisWeekStore`, which also tells the Crews.
    var notOn: NotOnThisWeek? = nil

    func place(id: String) -> WatchedPlace? { places.first { $0.id == id } }

    /// Location can say something about this class: it has a place, and the place is known. Any other
    /// class is never tracked and never Missed by the tracker (`LocationVerdict`).
    func canTrack(_ occ: ClassOccurrence) -> Bool { occ.meeting.hasPlace && place(id: occ.meeting.placeID) != nil }

    /// The places iOS watches: the buildings of classes still to come, and with one of those the rings. None
    /// once the term is over.
    func placesToWatch(now: Date, calendar: Calendar = .current) -> [WatchedPlace] {
        let today = calendar.startOfDay(for: now)
        let coming = Set(meetings.filter { $0.hasPlace && $0.termEnd >= today }.map(\.placeID))
        let buildings = places.filter { $0.kind == .building && coming.contains($0.id) }
        return buildings.isEmpty ? [] : places.filter { $0.kind != .building } + buildings
    }

    /// Occurrence ids marked "Not on this week".
    var notOnIDs: Set<String> { notOn?.occurrenceIDs ?? [] }

    /// All class sessions that start on the given day, in local time, honouring each meeting's
    /// recurrence. Sessions marked "Not on this week" are left out (no tracking, reminder, camera
    /// window, backfill result or "classes left"), unless `includingNotOn` (screens that list them
    /// to offer the undo).
    func occurrences(on day: Date, calendar: Calendar = .current, includingNotOn: Bool = false) -> [ClassOccurrence] {
        let midnight = calendar.startOfDay(for: day)
        let skipped = includingNotOn ? [] : notOnIDs
        return meetings
            .filter { $0.meets(on: midnight, calendar: calendar) }
            .compactMap { m -> ClassOccurrence? in
                guard let time = ClassTime.session(on: midnight, startMinute: m.startMinute, endMinute: m.endMinute,
                                                   calendar: calendar) else { return nil }
                let occ = ClassOccurrence(meeting: m, start: time.start, end: time.end)
                return skipped.contains(occ.id) ? nil : occ
            }
            .sorted { $0.start < $1.start }
    }

    func occurrences(from: Date, days: Int, calendar: Calendar = .current,
                     includingNotOn: Bool = false) -> [ClassOccurrence] {
        (0..<days).flatMap { offset -> [ClassOccurrence] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: from) else { return [] }
            return occurrences(on: day, calendar: calendar, includingNotOn: includingNotOn)
        }
    }

    /// The session with this occurrence id, also when it's marked "Not on this week".
    func occurrence(id: String, calendar: Calendar = .current) -> ClassOccurrence? {
        guard let day = ClassOccurrence.day(ofID: id) else { return nil }
        return occurrences(on: day, calendar: calendar, includingNotOn: true).first { $0.id == id }
    }

    /// Marks a session "Not on this week". Throws `NotOnThisWeekError.classEnded` once it is over.
    mutating func markNotOn(_ occ: ClassOccurrence, at now: Date) throws {
        var marks = notOn ?? NotOnThisWeek()
        try marks.mark(TimetableOccurrence(id: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start,
                                           scheduledEnd: occ.end), at: now)
        notOn = marks
    }

    /// Undoes a mark, while the class hasn't ended. Not marked: nothing changes.
    mutating func undoNotOn(_ occurrenceID: String, at now: Date) throws {
        guard var marks = notOn else { return }
        try marks.undo(occurrenceID, at: now)
        notOn = marks.isEmpty ? nil : marks
    }

    /// The class being watched right now (inside its grace window), if any. `trackable`: only one
    /// location can say something about (`canTrack`), as the tracker asks.
    func currentOccurrence(at now: Date = .now, trackable: Bool = false) -> ClassOccurrence? {
        occurrences(on: now).first { $0.watchStart <= now && now <= $0.watchEnd && (!trackable || canTrack($0)) }
    }

    /// The next class starting within `window` seconds, if any. `trackable` as above.
    func upcomingOccurrence(within window: TimeInterval, at now: Date = .now, trackable: Bool = false) -> ClassOccurrence? {
        occurrences(from: now, days: 2).first {
            $0.start > now && $0.start.timeIntervalSince(now) <= window && (!trackable || canTrack($0))
        }
    }
}
