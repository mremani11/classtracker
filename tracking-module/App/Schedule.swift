import Foundation
import CoreLocation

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
struct ClassMeeting: Codable, Hashable, Identifiable {
    var id: String
    var className: String
    var placeID: String
    /// 1 = Sunday ... 7 = Saturday (Calendar.weekday).
    var weekday: Int
    /// Minutes after local midnight.
    var startMinute: Int
    var endMinute: Int
    var termStart: Date
    var termEnd: Date
    /// Test classes (home, library) never count toward a real bet.
    var isTest: Bool = false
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
    var halfwayPoint: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }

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

    func place(id: String) -> WatchedPlace? { places.first { $0.id == id } }

    /// All class sessions that start on the given day, in local time.
    func occurrences(on day: Date, calendar: Calendar = .current) -> [ClassOccurrence] {
        let weekday = calendar.component(.weekday, from: day)
        let midnight = calendar.startOfDay(for: day)
        return meetings
            .filter { $0.weekday == weekday && midnight >= calendar.startOfDay(for: $0.termStart) && midnight <= $0.termEnd }
            .compactMap { m in
                guard let start = calendar.date(byAdding: .minute, value: m.startMinute, to: midnight),
                      let end = calendar.date(byAdding: .minute, value: m.endMinute, to: midnight) else { return nil }
                return ClassOccurrence(meeting: m, start: start, end: end)
            }
            .sorted { $0.start < $1.start }
    }

    func occurrences(from: Date, days: Int, calendar: Calendar = .current) -> [ClassOccurrence] {
        (0..<days).flatMap { offset -> [ClassOccurrence] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: from) else { return [] }
            return occurrences(on: day, calendar: calendar)
        }
    }

    /// The class being watched right now (inside its grace window), if any.
    func currentOccurrence(at now: Date = .now) -> ClassOccurrence? {
        occurrences(on: now).first { $0.watchStart <= now && now <= $0.watchEnd }
    }

    /// The next class starting within `window` seconds, if any.
    func upcomingOccurrence(within window: TimeInterval, at now: Date = .now) -> ClassOccurrence? {
        occurrences(from: now, days: 2).first { $0.start > now && $0.start.timeIntervalSince(now) <= window }
    }
}
