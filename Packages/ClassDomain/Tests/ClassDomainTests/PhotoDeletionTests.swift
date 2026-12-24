import XCTest
@testable import ClassDomain

/// Deleting a photo I posted: from which Crews, and the words around it.
final class PhotoDeletionTests: XCTestCase {
    func testEveryCrewThatHasItInTheOrderOfMyCrews() {
        let copies = PhotoDeletion.copies(crewIDs: ["a", "b", "c"], found: [["b": "b1"], ["a": "a1", "b": "b1", "left": "x"]])
        XCTAssertEqual(copies, [.init(crewID: "a", photoID: "a1"), .init(crewID: "b", photoID: "b1")])
        XCTAssertEqual(PhotoDeletion.copies(crewIDs: ["a"], found: [["a": "a1"], ["a": "a2"]]).map(\.photoID), ["a1", "a2"],
                       "posted there twice: both go")
        XCTAssertEqual(PhotoDeletion.copies(crewIDs: ["a"], found: []), [])
    }

    func testTheQuestionSaysWhatGoesAndWhatStays() {
        XCTAssertEqual(PhotoDeletion.message(crews: ["Lab Rats", "Roomies"], keepsCopy: true, isFromEarlierWeek: false),
                       "It disappears from Lab Rats and Roomies, with its comments and reactions. The class still counts like before, "
                           + "and your own copy stays in your calendar in Me. You can’t undo this.")
        let older = PhotoDeletion.message(crews: ["A", "B", "C", "D"], keepsCopy: false, isFromEarlierWeek: true)
        XCTAssertTrue(older.contains("all 4 Crews you posted it to"))
        XCTAssertTrue(older.contains("weekly page"))
        XCTAssertTrue(older.contains("gone for good"))
        XCTAssertFalse(older.contains("your own copy stays"))
    }

    func testOneCrewThatFailsIsNamed() {
        XCTAssertNil(PhotoDeletion.problem(deletedFrom: ["A", "B"], failed: []))
        XCTAssertEqual(PhotoDeletion.problem(deletedFrom: ["A"], failed: [(name: "B", reason: "No connection.")]),
                       "Deleted from A. Not deleted from B: No connection.")
        XCTAssertEqual(PhotoDeletion.problem(deletedFrom: [], failed: [(name: "B", reason: "No connection.")]),
                       "Not deleted from B: No connection.")
    }
}
