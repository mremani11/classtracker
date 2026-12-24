import Foundation
import SwiftData
import ClassDomain

/// SwiftData copy of a timetable class: the source of truth for the timetable.
/// The tracker's `Schedule` is derived from it on every save (`TimetableSync.push`).
@Model
final class TimetableClass {
    @Attribute(.unique) var classID: String
    var name: String
    /// `ClassMeeting.noPlaceID` (an empty string) for a class without a place.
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
        TimetableRecurrenceStore.set(entry.recurrence, for: entry.id)
    }

    /// The recurrence lives in `TimetableRecurrenceStore`, not in this model, so the SwiftData
    /// schema (and every saved timetable) stays exactly as it was.
    var entry: TimetableEntry {
        TimetableEntry(id: classID, name: name, placeID: placeID, weekdays: weekdays,
                       startMinute: startMinute, endMinute: endMinute, termStart: termStart, termEnd: termEnd,
                       revision: revision, effectiveFrom: effectiveFrom,
                       retired: (try? JSONDecoder().decode([ClassMeeting].self, from: retiredMeetingsData)) ?? [],
                       archivedAt: archivedAt,
                       recurrence: TimetableRecurrenceStore.recurrence(for: classID))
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
        TimetableRecurrenceStore.set(e.recurrence, for: classID)
    }
}

/// Each timetable class's recurrence (stage 7), beside the SwiftData model: JSON
/// `[classID: MeetingRecurrence]` in the App Group defaults. Weekly classes have no entry, so a
/// timetable saved before stage 7 reads as all weekly. New key only; nothing else is touched.
enum TimetableRecurrenceStore {
    static let key = "timetable.recurrence.v1"

    static func recurrence(for classID: String, defaults: UserDefaults = AppGroup.defaults) -> MeetingRecurrence {
        all(defaults)[classID] ?? .weekly
    }

    static func set(_ recurrence: MeetingRecurrence, for classID: String, defaults: UserDefaults = AppGroup.defaults) {
        var map = all(defaults)
        guard map[classID] ?? .weekly != recurrence else { return }
        map[classID] = recurrence == .weekly ? nil : recurrence
        if let data = try? JSONEncoder().encode(map) { defaults.set(data, forKey: key) }
    }

    static func all(_ defaults: UserDefaults = AppGroup.defaults) -> [String: MeetingRecurrence] {
        guard let data = defaults.data(forKey: key),
              let map = try? JSONDecoder().decode([String: MeetingRecurrence].self, from: data) else { return [:] }
        return map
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
        let classes: [TimetableClass], places: [TimetablePlace]
        do {
            classes = try context.fetch(FetchDescriptor<TimetableClass>())
            places = try context.fetch(FetchDescriptor<TimetablePlace>())
        } catch {
            // Not the same as an empty timetable: writing that would wipe the tracker's schedule.
            TrackingLog.write("timetable.fetch_failed", ["err": "\(error)"])
            return
        }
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
