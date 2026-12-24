import XCTest
import UIKit
import ClassDomain
@testable import ClassTracker

/// A class photo on its way into the archive: saved at the first shot, the selfie added later, and kept
/// for another try when saving fails.
@MainActor
final class ClassPhotoSaveTests: XCTestCase {
    private var directory = URL(fileURLWithPath: "/")
    private var saved: [String] = []

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cps-\(UUID().uuidString)", isDirectory: true)
        saved = []
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private let image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 80)).image { ctx in
        UIColor.systemTeal.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 80))
    }

    private var occurrence: ClassOccurrence {
        let start = Date(timeIntervalSince1970: 1_768_298_400)
        let meeting = ClassMeeting(id: "bio#r0#d3", className: "Bio 101", placeID: "sci", weekday: 3, startMinute: 600,
                                   endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        return ClassOccurrence(meeting: meeting, start: start, end: start.addingTimeInterval(3000))
    }

    private func make(_ store: PhotoStore, waitsForSelfie: Bool = true,
                      process: @escaping (UIImage) -> ProcessedPhoto? = PhotoProcessing.process) -> ClassPhotoSave {
        ClassPhotoSave(main: image, waitsForSelfie: waitsForSelfie, occurrence: occurrence,
                       takenAt: Date(timeIntervalSince1970: 1_768_298_500), store: store, process: process) {
            self.saved.append($0.id)
        }
    }

    private func failure(_ save: ClassPhotoSave) async -> ClassPhotoSave.Failure? {
        do {
            _ = try await save.save()
            return nil
        } catch {
            return error as? ClassPhotoSave.Failure
        }
    }

    /// Closing the camera, or iOS ending the app, after the first shot: what is on disk then counts.
    func testTheFirstShotIsSavedBeforeTheSelfie() async throws {
        let first = try await make(PhotoStore(directory: directory)).save()
        XCTAssertNil(first.selfie)
        XCTAssertNotNil(first.photo)
        XCTAssertEqual(saved, [first.record.id])
        let later = PhotoStore(directory: directory)
        XCTAssertEqual(later.photos.map(\.id), [first.record.id])
        XCTAssertTrue(later.hasPhoto(occurrenceID: occurrence.id))
        XCTAssertEqual(later.photos[0].takenAt, Date(timeIntervalSince1970: 1_768_298_500), "the moment of the first shot")
    }

    func testTheSelfieIsAddedToThatRecord() async throws {
        let save = make(PhotoStore(directory: directory))
        let first = try await save.save()
        save.complete(selfie: image)
        let both = try await save.save()
        XCTAssertEqual(both.record.id, first.record.id)
        XCTAssertNotNil(both.selfie)
        let later = PhotoStore(directory: directory)
        XCTAssertEqual(later.photos.count, 1)
        XCTAssertNotNil(later.selfieData(for: try XCTUnwrap(later.photos.first)))
        XCTAssertEqual(saved.count, 1, "the class is told once")
    }

    /// The selfie comes while the photo is still being saved.
    func testAQuickSelfieWaitsForThePhoto() async throws {
        let store = PhotoStore(directory: directory)
        let save = make(store)
        let first = Task { try await save.save().record.id }
        await Task.yield()
        save.complete(selfie: image)
        let both = try await save.save()
        let firstID = try await first.value
        XCTAssertEqual(firstID, both.record.id)
        XCTAssertNotNil(both.record.selfieBytes)
        XCTAssertEqual(store.photos.count, 1)
        XCTAssertEqual(saved.count, 1)
    }

    func testSkippingTheSelfieKeepsThePhoto() async throws {
        let store = PhotoStore(directory: directory)
        let save = make(store)
        _ = try await save.save()
        save.complete(selfie: nil)
        let out = try await save.save()
        XCTAssertNil(out.record.selfieBytes)
        XCTAssertEqual(store.photos.count, 1)
    }

    func testAFailedSaveKeepsThePictureForAnotherTry() async throws {
        let store = PhotoStore(directory: directory)
        let save = make(store, waitsForSelfie: false)
        save.complete(selfie: image)
        try FileManager.default.removeItem(at: directory)   // nothing can be written now
        let failed = await failure(save)
        XCTAssertEqual(failed, .photo)
        XCTAssertEqual(saved, [])
        XCTAssertEqual(store.photos.count, 0)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let out = try await save.save()
        XCTAssertNotNil(out.record.selfieBytes)
        XCTAssertEqual(PhotoStore(directory: directory).photos.map(\.id), [out.record.id])
        XCTAssertEqual(saved, [out.record.id])
    }

    /// No room for the second or third file: the ones before it don't stay behind.
    func testAFailedSaveLeavesNoFilesBehind() throws {
        struct Full: Error {}
        let photo = ProcessedPhoto(archive: Data([1]), share: Data([2]))
        for ending in ["-share.jpg", "-selfie.jpg"] {
            var written = 0
            let store = PhotoStore(directory: directory) { data, url in
                if url.lastPathComponent.hasSuffix(ending) { throw Full() }
                try data.write(to: url, options: .atomic)
                written += 1
            }
            XCTAssertThrowsError(try store.add(photo, occurrence: occurrence, selfie: Data([3])))
            XCTAssertGreaterThan(written, 0)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [], ending)
            XCTAssertTrue(store.photos.isEmpty)
        }
        // A photo that is in stays when the next one fails.
        let kept = try PhotoStore(directory: directory).add(photo, occurrence: occurrence, selfie: Data([3]))
        let full = PhotoStore(directory: directory) { _, _ in throw Full() }
        XCTAssertThrowsError(try full.add(photo, occurrence: occurrence))
        XCTAssertEqual(full.data(for: kept, variant: .archive), Data([1]))
        XCTAssertEqual(full.data(for: kept, variant: .share), Data([2]))
        XCTAssertEqual(full.selfieData(for: kept), Data([3]))
    }

    // MARK: Whether the Snap button is there (`CheckInStatus.photographed`)

    func testOnlyAPhotoThatIsReallySavedCounts() async throws {
        let store = PhotoStore(directory: directory)
        let list = directory.appendingPathComponent("photos.json")
        try FileManager.default.createDirectory(at: list.appendingPathComponent("x", isDirectory: true), withIntermediateDirectories: true)
        let save = make(store)
        let failed = await failure(save)
        XCTAssertEqual(failed, .photo, "the screen says it couldn't be saved")
        XCTAssertFalse(CheckInStatus.photographed(in: store).contains(occurrence.id), "so there is still one to take")
        try FileManager.default.removeItem(at: list)
        _ = try await save.save()
        XCTAssertTrue(CheckInStatus.photographed(in: store).contains(occurrence.id))
        XCTAssertTrue(CheckInStatus.photographed(in: PhotoStore(directory: directory)).contains(occurrence.id), "also after a restart")
    }

    /// The camera can be closed while the photo is still being made smaller.
    func testAPhotoOnItsWayAlreadyCounts() async throws {
        for works in [true, false] {
            let store = PhotoStore(directory: directory.appendingPathComponent("\(works)", isDirectory: true))
            let goOn = DispatchSemaphore(value: 0)
            let processing = expectation(description: "being made smaller")
            let save = make(store) { image in
                processing.fulfill()
                goOn.wait()
                return works ? PhotoProcessing.process(image) : nil
            }
            let result = Task { await self.failure(save) }
            await fulfillment(of: [processing], timeout: 60)
            XCTAssertEqual(store.photos.count, 0)
            XCTAssertTrue(CheckInStatus.photographed(in: store).contains(occurrence.id))
            goOn.signal()
            let failed = await result.value
            XCTAssertEqual(failed, works ? nil : .tooBig)
            XCTAssertEqual(CheckInStatus.beingSaved, [])
            XCTAssertEqual(CheckInStatus.photographed(in: store).contains(occurrence.id), works)
        }
    }

    /// The pictures were written but the list wasn't: trying again must not keep the photo twice.
    func testAFailedListIsWrittenAgainWithoutADuplicate() async throws {
        let store = PhotoStore(directory: directory)
        let list = directory.appendingPathComponent("photos.json")
        let inTheWay = list.appendingPathComponent("x", isDirectory: true)
        try FileManager.default.createDirectory(at: inTheWay, withIntermediateDirectories: true)
        let save = make(store)
        let failed = await failure(save)
        XCTAssertEqual(failed, .photo)
        try FileManager.default.removeItem(at: list)
        let out = try await save.save()
        XCTAssertEqual(store.photos.count, 1)
        XCTAssertEqual(PhotoStore(directory: directory).photos.map(\.id), [out.record.id])
        XCTAssertEqual(saved.count, 1)
    }

    func testAFailedSelfieLeavesThePhotoAlone() async throws {
        let store = PhotoStore(directory: directory)
        let save = make(store)
        let first = try await save.save()
        save.complete(selfie: image)
        let aside = directory.appendingPathExtension("aside")
        try FileManager.default.moveItem(at: directory, to: aside)
        let failed = await failure(save)
        XCTAssertEqual(failed, .selfie)
        try FileManager.default.moveItem(at: aside, to: directory)
        XCTAssertEqual(PhotoStore(directory: directory).photos.map(\.id), [first.record.id], "it still counts")
        save.complete(selfie: nil)
        let without = try await save.save()
        XCTAssertNil(without.selfie, "going on without it")
        save.complete(selfie: image)
        let out = try await save.save()
        XCTAssertEqual(out.record.id, first.record.id)
        XCTAssertNotNil(out.record.selfieBytes, "or with it, at the second try")
    }

    func testAPictureThatCantBeMadeSmallEnough() async {
        let failed = await failure(make(PhotoStore(directory: directory), process: { _ in nil }))
        XCTAssertEqual(failed, .tooBig)
    }

    func testTheStoreNeverReplacesASelfie() throws {
        let store = PhotoStore(directory: directory)
        let photo = ProcessedPhoto(archive: Data([1]), share: Data([2]))
        let record = try store.add(photo, occurrence: occurrence)
        XCTAssertNil(try store.addSelfie(Data(count: PhotoBudget.maxSelfieBytes + 1), to: record.id).selfieBytes)
        XCTAssertNil(try store.addSelfie(Data(), to: record.id).selfieBytes)
        XCTAssertEqual(try store.addSelfie(Data([7]), to: record.id).selfieBytes, 1)
        let again = try store.addSelfie(Data([8, 8]), to: record.id)
        XCTAssertEqual(store.selfieData(for: again), Data([7]))
        XCTAssertThrowsError(try store.addSelfie(Data([7]), to: "unknown"))
    }
}
