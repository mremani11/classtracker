import Foundation
import Observation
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
        TimetableDayTimesStore.set(entry.dayTimes, for: entry.id, row: .init(entry))
    }

    /// The recurrence and the days with a time of their own live in `TimetableRecurrenceStore` and
    /// `TimetableDayTimesStore`, not in this model, so the SwiftData schema (and every saved timetable)
    /// stays exactly as it was.
    var entry: TimetableEntry {
        TimetableEntry(id: classID, name: name, placeID: placeID, weekdays: weekdays,
                       startMinute: startMinute, endMinute: endMinute, termStart: termStart, termEnd: termEnd,
                       revision: revision, effectiveFrom: effectiveFrom,
                       retired: savedRetired ?? retiredInTracker,
                       archivedAt: archivedAt,
                       recurrence: TimetableRecurrenceStore.recurrence(for: classID),
                       dayTimes: TimetableDayTimesStore.days(for: classID, row: .init(revision: revision, weekdays: weekdays,
                                                                                      startMinute: startMinute, endMinute: endMinute)))
    }

    /// Nil = they're there but can't be read.
    private var savedRetired: [ClassMeeting]? {
        if retiredMeetingsData.isEmpty { return [] }
        return try? JSONDecoder().decode([ClassMeeting].self, from: retiredMeetingsData)
    }

    /// Neither ours nor the tracker's copy can be read. Then the class can't be changed: its past would be gone.
    var hasUnreadablePast: Bool {
        savedRetired == nil && SavedJSON.read(Schedule.self, key: "schedule.v1", from: AppGroup.defaults) == nil
    }

    /// The same meetings as the tracker has them, for when ours can't be read: past classes, and those that go on
    /// until a change.
    private var retiredInTracker: [ClassMeeting] {
        let schedule = SavedJSON.read(Schedule.self, key: "schedule.v1", from: AppGroup.defaults) ?? Schedule()
        return TimetableConversion.retired(of: classID, revision: archivedAt == nil ? revision : nil, in: schedule)
    }

    static let retiredCopiesKey = "timetable.retired"

    func update(from e: TimetableEntry) {
        if savedRetired == nil { SavedJSON.setAside(retiredMeetingsData, key: Self.retiredCopiesKey, in: AppGroup.defaults) }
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
        TimetableDayTimesStore.set(e.dayTimes, for: classID, row: .init(e))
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
        SavedJSON.read([String: MeetingRecurrence].self, key: key, from: defaults) ?? [:]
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
///
/// When it can't be opened there is no container, and so no timetable to show or change (`TimetableGate`).
/// Never a stand-in in memory: that looks like an empty timetable, and the first class added to it would
/// replace the tracker's whole schedule. The files on disk are left exactly as they are.
@MainActor
@Observable
final class TimetableStore {
    static let shared = TimetableStore()
    /// Nil while the timetable can't be opened.
    static var container: ModelContainer? { shared.container }

    private(set) var container: ModelContainer?
    /// The days with a time of their own are there but can't be read (`TimetableDayTimesStore`). Then the
    /// timetable isn't shown or changed either: it would have wrong times.
    private(set) var cannotReadDayTimes = false
    /// Classes whose times weren't found when they were brought back, to say so until it's been read.
    var timesNotFound: [String] = []
    @ObservationIgnored private let open: @MainActor () throws -> ModelContainer

    /// `open`: replaceable for tests.
    init(open: @escaping @MainActor () throws -> ModelContainer = {
        try ModelContainer(for: TimetableClass.self, TimetablePlace.self)
    }) {
        self.open = open
        retry()
    }

    /// Opens the timetable if it isn't open yet. True when it is.
    @discardableResult
    func retry() -> Bool {
        cannotReadDayTimes = TimetableDayTimesStore.isUnreadable()
        guard container == nil else { return true }
        do {
            container = try self.open()
            return true
        } catch {
            TrackingLog.write("timetable.store_failed", ["err": "\(error)"])
            return false
        }
    }

    /// Takes the times that can't be read from the tracker's `schedule`, which has the right one under the id
    /// of every meeting. They have to be the same: those ids are also those of past classes, so another time
    /// would change what has been. Rooms of single days are lost. A copy of what was there is kept.
    /// A class the tracker doesn't have like this gets one time for all its days, and is in `timesNotFound`.
    ///
    /// - Returns: false when the timetable can't be read either. Nothing has changed.
    @discardableResult
    func restoreDayTimes(from schedule: Schedule) -> Bool {
        guard let container, let classes = try? container.mainContext.fetch(FetchDescriptor<TimetableClass>()) else { return false }
        let lost = namesWithoutTimes(in: schedule)
        var map: [String: [TimetableDayTimesStore.Version]] = [:]
        for entry in classes.map(\.entry) where !entry.isArchived {
            let days = TimetableConversion.dayTimes(of: entry, in: schedule)
            if !days.isEmpty { map[entry.id] = [.init(row: .init(entry), days: days)] }
        }
        TimetableDayTimesStore.replaceUnreadable(with: map)
        timesNotFound = lost
        return retry()
    }

    /// The classes whose times the tracker can't tell either (`TimetableConversion.unknownTimes`).
    func namesWithoutTimes(in schedule: Schedule, calendar: Calendar = .current) -> [String] {
        let classes = (try? container?.mainContext.fetch(FetchDescriptor<TimetableClass>())) ?? []
        let names = TimetableConversion.unknownTimes(classes.map(\.entry), in: schedule, calendar: calendar).map(\.name)
        return Set(names).sorted()
    }
}

/// Writes the timetable into the tracker.
@MainActor
enum TimetableSync {
    /// Saves the context, converts the whole timetable and writes `TrackingEngine.shared.schedule`
    /// (which re-registers regions and class-start reminders). Test classes are preserved.
    ///
    /// `save`, `read`: replaceable for tests.
    ///
    /// - Returns: false when it isn't saved, or the tracker didn't get it.
    @discardableResult
    static func push(_ context: ModelContext,
                     save: @MainActor (ModelContext) throws -> Void = { try $0.save() },
                     read: @MainActor (ModelContext) throws -> (classes: [TimetableClass], places: [TimetablePlace]) = {
                         (classes: try $0.fetch(FetchDescriptor<TimetableClass>()), places: try $0.fetch(FetchDescriptor<TimetablePlace>()))
                     }) -> Bool {
        var isSaved = true
        do { try save(context) } catch {
            isSaved = false
            TrackingLog.write("timetable.save_failed", ["err": "\(error)"])
        }
        let classes: [TimetableClass], places: [TimetablePlace]
        do {
            let found = try read(context)
            classes = found.classes
            places = found.places
        } catch {
            // Not the same as an empty timetable: writing that would wipe the tracker's schedule.
            TrackingLog.write("timetable.fetch_failed", ["err": "\(error)"])
            return false
        }
        guard !classes.contains(where: \.hasUnreadablePast) else {
            TrackingLog.write("timetable.past_unreadable")
            return false
        }
        guard !TimetableDayTimesStore.isUnreadable() else {
            // The same: the tracker keeps the right times it has.
            TrackingLog.write("timetable.day_times_unreadable")
            return false
        }
        if isSaved {
            let rows = classes.filter { $0.archivedAt == nil }.map { ($0.classID, TimetableDayTimesStore.Row($0.entry)) }
            TimetableDayTimesStore.keepOnly(Dictionary(rows, uniquingKeysWith: { first, _ in first }))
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
        return isSaved
    }

    static let problem = "That isn’t saved yet. Check that your iPhone has space left, then try again."
}
