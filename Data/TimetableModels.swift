import Foundation
import SwiftData

/// SwiftData copy of a timetable class: the source of truth for the timetable.
/// The tracker's `Schedule` is derived from it on every save (`TimetableSync.push`).
@Model
final class TimetableClass {
    @Attribute(.unique) var classID: String
    var name: String
    var placeID: String
    var weekdays: [Int]
    var startMinute: Int
    var endMinute: Int
    var termStart: Date
    var termEnd: Date
    var revision: Int
    var effectiveFrom: Date?
    /// JSON `[ClassMeeting]`: meetings of earlier revisions (see `TimetableEntry.retired`).
    var retiredMeetingsData: Data
    var archivedAt: Date?
    var createdAt: Date

    init(entry: TimetableEntry, createdAt: Date = .now) {
        classID = entry.id
        name = entry.name
        placeID = entry.placeID
        weekdays = entry.weekdays
        startMinute = entry.startMinute
        endMinute = entry.endMinute
        termStart = entry.termStart
        termEnd = entry.termEnd
        revision = entry.revision
        effectiveFrom = entry.effectiveFrom
        retiredMeetingsData = (try? JSONEncoder().encode(entry.retired)) ?? Data()
        archivedAt = entry.archivedAt
        self.createdAt = createdAt
    }

    var entry: TimetableEntry {
        TimetableEntry(id: classID, name: name, placeID: placeID, weekdays: weekdays,
                       startMinute: startMinute, endMinute: endMinute, termStart: termStart, termEnd: termEnd,
                       revision: revision, effectiveFrom: effectiveFrom,
                       retired: (try? JSONDecoder().decode([ClassMeeting].self, from: retiredMeetingsData)) ?? [],
                       archivedAt: archivedAt)
    }

    func update(from e: TimetableEntry) {
        name = e.name
        placeID = e.placeID
        weekdays = e.weekdays
        startMinute = e.startMinute
        endMinute = e.endMinute
        termStart = e.termStart
        termEnd = e.termEnd
        revision = e.revision
        effectiveFrom = e.effectiveFrom
        retiredMeetingsData = (try? JSONEncoder().encode(e.retired)) ?? Data()
        archivedAt = e.archivedAt
    }
}

/// SwiftData copy of a watched place: a building (shared by every class in it) or a ring.
@Model
final class TimetablePlace {
    @Attribute(.unique) var placeID: String
    var name: String
    var kindRaw: String
    var latitude: Double
    var longitude: Double
    var radius: Double

    init(place: WatchedPlace) {
        placeID = place.id
        name = place.name
        kindRaw = place.kind.rawValue
        latitude = place.latitude
        longitude = place.longitude
        radius = place.radius
    }

    var kind: WatchedPlace.Kind { WatchedPlace.Kind(rawValue: kindRaw) ?? .building }

    var watchedPlace: WatchedPlace {
        WatchedPlace(id: placeID, name: name, kind: kind, latitude: latitude, longitude: longitude, radius: radius)
    }

    func update(from p: WatchedPlace) {
        name = p.name
        kindRaw = p.kind.rawValue
        latitude = p.latitude
        longitude = p.longitude
        radius = p.radius
    }
}

/// The timetable's on-disk store.
enum TimetableStore {
    @MainActor static let container: ModelContainer = {
        do {
            return try ModelContainer(for: TimetableClass.self, TimetablePlace.self)
        } catch {
            TrackingLog.write("timetable.store_failed", ["err": "\(error)"])
            // Never crash the app over the timetable: fall back to memory (logged above).
            return try! ModelContainer(for: TimetableClass.self, TimetablePlace.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
    }()
}

/// Writes the timetable into the tracker.
@MainActor
enum TimetableSync {
    /// Saves the context, converts the whole timetable and writes `TrackingEngine.shared.schedule`
    /// (which re-registers regions and class-start reminders). Test classes are preserved.
    static func push(_ context: ModelContext) {
        do { try context.save() } catch { TrackingLog.write("timetable.save_failed", ["err": "\(error)"]) }
        let classes = (try? context.fetch(FetchDescriptor<TimetableClass>())) ?? []
        let places = (try? context.fetch(FetchDescriptor<TimetablePlace>())) ?? []
        let schedule = TimetableConversion.schedule(entries: classes.map(\.entry),
                                                    places: places.map(\.watchedPlace),
                                                    preserving: TrackingEngine.shared.schedule,
                                                    calendar: .current)
        TrackingEngine.shared.schedule = schedule
        TrackingLog.write("timetable.push", ["classes": classes.filter { $0.archivedAt == nil }.count,
                                             "meetings": schedule.meetings.count,
                                             "places": schedule.places.count])
        AppDataModel.shared.reload()
    }
}
