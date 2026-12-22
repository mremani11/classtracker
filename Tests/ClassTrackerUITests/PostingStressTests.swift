import XCTest

/// Posts a photo many times, each time right after opening the app: once the app stopped answering there
/// (scripts/e2e/run-posting.sh writes down what it was doing when that happens again).
final class PostingStressTests: XCTestCase {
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
        for i in 1...15 {
            a.launch(classInProgress: true)
            a.takePhoto()
            a.tap(a.element("camera.caption"), "the caption field")
            if a.app.keyboards.firstMatch.waitForExistence(timeout: 20) {
                a.app.typeText("Photo \(i)\n")
            } else {
                a.screenshot("no-keyboard-\(i)")
                print("Photo \(i): no keyboard after tapping the caption")
            }
            a.tap(a.element("camera.post"), "Post photo")
            a.seeGone(a.element("camera.post"), "the post screen (photo \(i))")
            print("Photo \(i) posted")
        }
    }
}
