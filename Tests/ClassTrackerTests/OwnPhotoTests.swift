import UIKit
import XCTest
import ClassDomain
@testable import ClassTracker

/// My own photo in a full-size view: the archive's copy, at the size the screen needs. Everywhere else the
/// small copy the Crew got.
@MainActor
final class OwnPhotoTests: XCTestCase {
    private func jpeg(height: CGFloat) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: height * 3 / 4, height: height)
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { $0.fill(CGRect(origin: .zero, size: size)) }
        return try XCTUnwrap(picture.jpegData(compressionQuality: 0.5))
    }

    private func height(_ image: UIImage?) -> Int? { image?.cgImage?.height }

    func testFullSizeViewsGetTheArchivesCopy() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("own-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PhotoStore(directory: directory), start = Date(timeIntervalSince1970: 1_768_400_000)
        let meeting = ClassMeeting(id: "bio", className: "Bio", placeID: "sci", weekday: 3, startMinute: 600, endMinute: 650,
                                   termStart: start, termEnd: start.addingTimeInterval(86_400))
        let photo = ProcessedPhoto(archive: try jpeg(height: 1600), share: try jpeg(height: 400))
        let record = try store.add(photo, occurrence: ClassOccurrence(meeting: meeting, start: start, end: start.addingTimeInterval(3000)))
        store.markShared(record.id, photoID: "me_1", groupID: "lab")
        let social = SocialModel()
        social.myPhotos = store

        let first = await social.smallFirst("me_1")
        XCTAssertEqual(height(first), 400, "something to draw while the sharp one is read")
        let again = await social.smallFirst("me_1")
        XCTAssertNil(again, "it can be drawn already")
        let friends = await social.smallFirst("ben_1")
        XCTAssertNil(friends, "a friend's photo has no sharper one")

        let sharp = await social.image("me_1", sharpUpTo: 1200)
        XCTAssertEqual(height(sharp), 1200, "no bigger than asked")
        XCTAssertEqual(height(social.cachedImage("me_1")), 1200, "drawn at once the next time")
        let afterSharp = await social.smallFirst("me_1")
        XCTAssertNil(afterSharp, "never back to the small one")
        let recap = await social.image("me_1")
        XCTAssertEqual(height(recap), 400, "recaps and exports stay light")
        let larger = await social.image("me_1", sharpUpTo: 3000)
        XCTAssertEqual(height(larger), 1600, "asked again for a larger view, never blown up")

        try FileManager.default.removeItem(at: store.fileURL(for: record, variant: .archive))
        let later = SocialModel()
        later.myPhotos = store
        let left = await later.image("me_1", sharpUpTo: 1200)
        XCTAssertEqual(height(left), 400, "the archive's file is gone: the shared copy")
    }
}
