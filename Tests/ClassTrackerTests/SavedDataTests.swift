import XCTest
import SwiftData
import ClassDomain
@testable import ClassTracker

/// Saved data that can't be read is never taken for "nothing saved" and written over.
@MainActor
final class SavedDataTests: XCTestCase {
    private struct Locked: Error {}

    private var directory: URL!
    private var defaults: UserDefaults!
    private let suite = "SavedDataTests-\(UUID().uuidString)"
    private var storeURL: URL { directory.appendingPathComponent("timetable.store") }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    private func openStore() throws -> ModelContainer {
        try ModelContainer(for: TimetableClass.self, TimetablePlace.self, configurations: ModelConfiguration(url: storeURL))
    }

    private func entry(_ id: String) -> TimetableEntry {
        TimetableEntry(id: id, name: "BIO 201", weekdays: [2], startMinute: 540, endMinute: 590,
                       termStart: Date(timeIntervalSince1970: 1_768_298_400), termEnd: Date(timeIntervalSince1970: 1_778_298_400))
    }

    // MARK: The timetable

    func testATimetableThatOpensLaterIsStillThere() throws {
        do {
            let context = ModelContext(try openStore())
            context.insert(TimetableClass(entry: entry("saved-bio")))
            try context.save()
        }
        var isLocked = true
        let store = TimetableStore(open: {
            if isLocked { throw Locked() }
            return try self.openStore()
        })
        XCTAssertNil(store.container, "no empty stand-in")
        XCTAssertFalse(store.retry())

        isLocked = false
        XCTAssertTrue(store.retry())
        let context = ModelContext(try XCTUnwrap(store.container))
        XCTAssertEqual(try context.fetch(FetchDescriptor<TimetableClass>()).map(\.classID), ["saved-bio"])
    }

    func testADamagedTimetableIsLeftAsItIs() throws {
        let damaged = Data(repeating: 0x41, count: 8192)
        try damaged.write(to: storeURL)
        let store = TimetableStore(open: { try self.openStore() })
        XCTAssertNil(store.container)
        XCTAssertEqual(try Data(contentsOf: storeURL), damaged)
    }

    func testATimetableThatCannotBeReadKeepsTheTrackersSchedule() throws {
        let before = TrackingEngine.shared.schedule
        defer { TrackingEngine.shared.schedule = before }
        TrackingEngine.shared.schedule = TimetableConversion.schedule(entries: [entry("saved-bio")], places: [], preserving: Schedule(),
                                                                      calendar: .current)
        let ids = TrackingEngine.shared.schedule.meetings.map(\.id)
        XCTAssertEqual(ids.count, 1)

        let container = try ModelContainer(for: TimetableClass.self, TimetablePlace.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        TimetableSync.push(ModelContext(container), read: { _ in throw Locked() })
        XCTAssertEqual(TrackingEngine.shared.schedule.meetings.map(\.id), ids)
    }

    // MARK: The Location setting

    /// Started before the first unlock: neither the setting nor "setup done" can be read.
    func testALockedPhoneDecidesNothingAboutLocation() {
        XCTAssertNil(LocationSetting.migrateIfNeeded(setupDone: false, authorization: .authorizedAlways, in: defaults))
        XCTAssertNil(defaults.object(forKey: LocationSetting.key), "nothing written over the real setting")

        LocationSetting.set(true, in: defaults)   // unlocked: the real setting is back
        XCTAssertEqual(LocationSetting.migrateIfNeeded(setupDone: false, authorization: .authorizedAlways, in: defaults), true)
    }

    func testOffStaysOffAndANewPhoneStartsOff() {
        XCTAssertEqual(LocationSetting.migrateIfNeeded(setupDone: false, authorization: .authorizedAlways, isOnScreen: true, in: defaults), false)
        XCTAssertEqual(LocationSetting.stored(in: defaults), false)
        XCTAssertEqual(LocationSetting.migrateIfNeeded(setupDone: true, authorization: .authorizedAlways, isOnScreen: true, in: defaults), false)
    }

    func testTheTrackerWaitsForTheSettingAndThenFollowsIt() {
        let group = AppGroup.defaults, standard = UserDefaults.standard
        let setting = group.object(forKey: LocationSetting.key), setup = standard.object(forKey: SetupView.doneKey)
        defer {
            group.set(setting, forKey: LocationSetting.key)
            standard.set(setup, forKey: SetupView.doneKey)
        }
        group.removeObject(forKey: LocationSetting.key)
        standard.removeObject(forKey: SetupView.doneKey)

        let engine = TrackingEngine.shared
        engine.bootstrap()
        XCTAssertTrue(engine.isSavedDataUnread)
        XCTAssertFalse(engine.readSavedDataAgain(isOnScreen: false), "still locked")
        XCTAssertNil(LocationSetting.stored())

        LocationSetting.set(false)
        XCTAssertTrue(engine.readSavedDataAgain(isOnScreen: false))
        XCTAssertFalse(engine.isSavedDataUnread)
        XCTAssertFalse(engine.readSavedDataAgain(isOnScreen: true), "only once")
    }

    // MARK: Results and notes

    func testNotesThatMakeNoSenseAreKeptBesideTheNewOnes() {
        let damaged = Data("{ not notes".utf8)
        defaults.set(damaged, forKey: "notes")
        let store = ResolutionStore(defaults: defaults, key: "notes")
        XCTAssertTrue(store.all().isEmpty)
        XCTAssertTrue(store.all().isEmpty)
        XCTAssertTrue(store.resolve("bio:20261201", note: "I was there", classEnd: .now))
        XCTAssertEqual(store.all().keys.sorted(), ["bio:20261201"])
        XCTAssertEqual(defaults.array(forKey: "notes.unreadable") as? [Data], [damaged], "once")
    }

    func testNothingSavedYetIsNotDamage() {
        XCTAssertTrue(ResolutionStore(defaults: defaults, key: "notes").all().isEmpty)
        XCTAssertNil(defaults.object(forKey: "notes.unreadable"))
    }
}
