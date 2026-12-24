import XCTest
import ClassDomain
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

/// Weekly pages and yearbooks can't be made again: one that can't be read is never written over.
@MainActor
final class SavedPagesSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("Pages-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private func files(in folder: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent(folder).path).sorted()
    }

    /// Before the first unlock the page exists but can't be opened. Played here by a folder in its place.
    func testAPageThatCannotBeOpenedYetIsLeftAlone() throws {
        let page = try XCTUnwrap(LabRats.story().page)
        let store = WeekPageStore(directory: directory)
        XCTAssertTrue(store.save(page, photo: Data([1, 2, 3])))
        let file = directory.appendingPathComponent("live/lab/\(page.weekID).json"), aside = directory.appendingPathComponent("aside")
        try FileManager.default.moveItem(at: file, to: aside)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)

        var worse = page
        worse.awards = []
        worse.photo = nil
        XCTAssertFalse(store.save(worse))
        XCTAssertFalse(store.save(worse, photo: Data([9])))

        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: aside, to: file)
        XCTAssertEqual(store.pages(crewID: "lab"), [page])
        XCTAssertEqual(store.photoData(for: page), Data([1, 2, 3]), "its picture too")
    }

    func testADamagedPageIsSetAsideWithItsPicture() throws {
        let page = try XCTUnwrap(LabRats.story().page)
        let store = WeekPageStore(directory: directory)
        store.save(page, photo: Data([1, 2, 3]))
        let damaged = Data("{ half a page".utf8)
        try damaged.write(to: directory.appendingPathComponent("live/lab/\(page.weekID).json"))

        XCTAssertTrue(store.save(page, photo: Data([4])))
        XCTAssertEqual(store.pages(crewID: "lab"), [page])
        XCTAssertEqual(store.photoData(for: page), Data([4]))
        let kept = try files(in: "live/lab").filter { $0.contains(".unreadable") }
        XCTAssertEqual(kept.count, 2)
        let folder = directory.appendingPathComponent("live/lab")
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(kept[0])), damaged)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(kept[1])), Data([1, 2, 3]))
        // Saving again doesn't make more copies.
        store.save(page, photo: Data([5]))
        XCTAssertEqual(try files(in: "live/lab").filter { $0.contains(".unreadable") }.count, 2)
    }

    func testYearbooksToo() throws {
        let start = Date(timeIntervalSince1970: 1_788_750_000)
        var book = Yearbook(crewID: "lab", crewName: "Lab Rats", semesterID: "2026-09-07", start: start, end: start.addingTimeInterval(9_000_000),
                            term: .fall, year: 2026, people: [.init(memberID: "jo", name: "Jo", attended: 3, counted: 4, picture: Data([7]))],
                            mine: nil, madeAt: start.addingTimeInterval(9_100_000))
        XCTAssertTrue(YearbookStore(directory: directory).save(book))
        let store = YearbookStore(directory: directory)
        XCTAssertEqual(store.books, [book])

        let file = directory.appendingPathComponent("lab/2026-09-07.json"), aside = directory.appendingPathComponent("aside")
        try FileManager.default.moveItem(at: file, to: aside)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let locked = YearbookStore(directory: directory)
        XCTAssertEqual(locked.books, [])
        book.crewName = "Lab Cats"
        XCTAssertFalse(locked.save(book))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: aside, to: file)
        XCTAssertEqual(locked.books.map(\.crewName), ["Lab Rats"], "read as soon as it can be")

        try Data("nope".utf8).write(to: file)
        XCTAssertTrue(locked.save(book))
        XCTAssertEqual(locked.books.map(\.crewName), ["Lab Cats"])
        XCTAssertEqual(try files(in: "lab").filter { $0.hasSuffix(".unreadable") }.count, 1)
    }
}
