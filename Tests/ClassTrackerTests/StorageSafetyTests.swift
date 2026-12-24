import XCTest
@testable import ClassTracker

/// What's kept on the phone survives a file that can't be read, and the log stays small.
final class StorageSafetyTests: XCTestCase {
    private var directory: URL!
    private var index: URL { directory.appendingPathComponent("photos.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("Storage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    @MainActor
    private func add(to store: PhotoStore) throws -> PhotoRecord {
        let start = Date(timeIntervalSince1970: 1_768_298_400)
        let meeting = ClassMeeting(id: "bio#r0#d3", className: "Bio 101", placeID: "sci", weekday: 3, startMinute: 600,
                                   endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        return try store.add(ProcessedPhoto(archive: Data([1]), share: Data([2])),
                             occurrence: ClassOccurrence(meeting: meeting, start: start, end: start.addingTimeInterval(3000)))
    }

    /// Before the first unlock the list exists but can't be opened. Played here by a folder in its place.
    @MainActor
    func testAListThatCannotBeOpenedYetIsNeverReplaced() throws {
        let old = try add(to: PhotoStore(directory: directory))
        let aside = directory.appendingPathComponent("aside.json")
        try FileManager.default.moveItem(at: index, to: aside)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)

        let store = PhotoStore(directory: directory)
        XCTAssertTrue(store.photos.isEmpty)
        XCTAssertThrowsError(try add(to: store), "not saved over a list nobody has read")
        let waiting = try XCTUnwrap(store.photos.first, "taken, but not in the list on disk yet")

        try FileManager.default.removeItem(at: index)
        try FileManager.default.moveItem(at: aside, to: index)
        let new = try add(to: store)
        XCTAssertEqual(Set(PhotoStore(directory: directory).photos.map(\.id)), [old.id, waiting.id, new.id])
    }

    @MainActor
    func testAListThatIsGoneDoesNotBlockSaving() throws {
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        let store = PhotoStore(directory: directory)
        try FileManager.default.removeItem(at: index)
        let new = try add(to: store)
        XCTAssertEqual(PhotoStore(directory: directory).photos.map(\.id), [new.id])
    }

    @MainActor
    func testADamagedListIsSetAsideNotOverwritten() throws {
        let damaged = Data("{ not a list".utf8)
        try damaged.write(to: index)
        let new = try add(to: PhotoStore(directory: directory))
        XCTAssertEqual(PhotoStore(directory: directory).photos.map(\.id), [new.id])
        let kept = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("photos-unreadable-") }
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(kept.first)), damaged)
    }

    func testTheLogKeepsItsNewestWholeLines() {
        let log = Data("one\ntwo\nthree\n".utf8)
        XCTAssertEqual(TrackingLog.newest(of: log, bytes: 100), log)
        XCTAssertEqual(TrackingLog.newest(of: log, bytes: 8), Data("three\n".utf8))
        XCTAssertEqual(TrackingLog.newest(of: Data("no end".utf8), bytes: 3), Data())
    }
}
