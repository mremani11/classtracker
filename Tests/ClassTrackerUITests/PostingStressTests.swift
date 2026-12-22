import XCTest

/// Posts a photo many times, each time right after opening the app, and counts how often the app freezes for
/// good on "Post photo" (seen first in the story, pull request 18). It keeps going
/// after a freeze: closes the app, opens it again and looks whether the photo got through after all.
/// Run by scripts/e2e/run-posting.sh, only when asked for.
final class PostingStressTests: XCTestCase {
    private static let times = 12

    @MainActor
    func testPostManyPhotos() {
        continueAfterFailure = false
        let a = TendanceApp(self, step: "post")
        a.launch()
        a.skipSetup()
        a.closeNewBadgeIfShown(wait: 10)
        a.openYourCrews()
        a.saveName(E2E.studentA)
        a.createCrew(E2E.crewA)
        a.createCrew(E2E.crewB)

        continueAfterFailure = true
        var frozen: [Int] = []
        for i in 1...Self.times {
            a.launch(classInProgress: true)
            a.takePhoto()
            a.tap(a.element("camera.caption"), "the caption field")
            if a.app.keyboards.firstMatch.waitForExistence(timeout: 30) { a.app.typeText("Photo \(i)\n") }
            let post = a.element("camera.post")
            a.tap(post, "Post photo")
            let deadline = Date().addingTimeInterval(40)
            while post.exists, Date() < deadline { Thread.sleep(forTimeInterval: 1) }
            if post.exists {
                frozen.append(i)
                a.screenshot("FAILED-photo-\(i)")
                a.app.terminate()
                a.launch()
                let isThere = a.reading("Photo \(i)").waitForExistence(timeout: 40)
                a.screenshot("photo-\(i)-after-opening-again")
                print("Photo \(i): the post screen never closed. After opening the app again it is \(isThere ? "" : "not ")on Home")
            } else {
                print("Photo \(i): posted")
            }
        }
        XCTAssertEqual(frozen, [], "The post screen never closed for these photos, of \(Self.times)")
    }
}
