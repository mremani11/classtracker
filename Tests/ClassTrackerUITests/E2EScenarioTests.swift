import XCTest

/// The two-phone scenario (scripts/e2e/run-scenario.sh runs one test per phase, in this order, on
/// simulator A or B; each simulator keeps its app state between phases):
///
/// 1. A: fresh install → setup (skipped) → name Ana → creates "Lab Rats", then "Roomies".
/// 2. B: fresh install → setup → name Ben → joins Lab Rats with A's invite code (from the script).
/// 3. A: a class is on (test hook) → takes a photo → caption → posts to Lab Rats only.
/// 4. B: sees A's photo in Lab Rats, reacts and comments.
/// 5. A: sees B's reaction and comment in Lab Rats; in Roomies there is no photo, and once the
///    class's photo window has closed, the class shows as attended (Verified).
///
/// The tests are not independent: run them through the script, not all at once.
final class E2EScenarioTests: XCTestCase {
    /// Called first in every test (instead of `setUp`, so everything runs on the main actor).
    @MainActor
    private func prepare() {
        continueAfterFailure = false
        // No system prompt is expected (setup is skipped, Location stays off, the camera is
        // simulated); if one shows anyway, dismiss it rather than hang.
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for title in ["Don’t Allow", "Don't Allow", "Not Now", "OK", "Allow"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
    }

    // MARK: 1. A sets up and creates two Crews

    @MainActor
    func test1_A_setupAndCreateCrews() {
        prepare()
        let a = TendanceApp(self, step: "1-A")
        a.launch()
        a.skipSetup()
        a.dismissRecapIfShown(wait: 5)

        a.openYourCrews()
        a.saveName(E2E.studentA)
        a.createCrew(E2E.crewA)
        a.screenshot("created-\(E2E.crewA)")
        a.reveal(a.element("crews.inviteCode"), "Lab Rats' invite code")
        a.screenshot("invite-code")

        a.createCrew(E2E.crewB)
        a.screenshot("created-\(E2E.crewB)")
    }

    // MARK: 2. B joins Lab Rats

    @MainActor
    func test2_B_joinLabRats() throws {
        prepare()
        let code = try XCTUnwrap(E2E.inviteCode, "The script passes Lab Rats' code as TEST_RUNNER_E2E_INVITE_CODE")
        let b = TendanceApp(self, step: "2-B")
        b.launch()
        b.skipSetup()
        b.dismissRecapIfShown(wait: 5)

        b.openYourCrews()
        b.saveName(E2E.studentB)
        b.joinCrew(code: code, expecting: E2E.crewA)
        b.screenshot("joined-\(E2E.crewA)")
        // Both students are members.
        b.expect(b.app.staticTexts[E2E.studentA], timeout: 30, "Ana in Lab Rats' members")
        b.screenshot("members")
    }

    // MARK: 3. A posts a class photo to Lab Rats only

    @MainActor
    func test3_A_postPhotoToLabRatsOnly() {
        prepare()
        let a = TendanceApp(self, step: "3-A")
        a.launch(classInProgress: true)
        a.dismissRecapIfShown()
        a.openFeed()
        a.screenshot("feed-before")

        a.takePhotoFromFeed()
        // Two Crews: a tick per Crew, all ticked by default. Untick Roomies.
        let labRats = a.expect(a.crewTick(E2E.crewA), "the Lab Rats tick")
        let roomies = a.expect(a.crewTick(E2E.crewB), "the Roomies tick")
        XCTAssertTrue(labRats.isSelected, "Lab Rats should be ticked by default")
        XCTAssertTrue(roomies.isSelected, "Roomies should be ticked by default")
        roomies.tap()
        XCTAssertFalse(roomies.isSelected, "Roomies should now be unticked")
        XCTAssertTrue(labRats.isSelected, "Lab Rats should still be ticked")

        a.type(E2E.caption + "\n", into: a.element("camera.caption"), "the caption field")
        a.screenshot("post-to-lab-rats-only")
        a.reveal(a.element("camera.post"), "Post").tap()
        a.expectGone(a.element("camera.post"), timeout: 30, "the post screen (Post didn't finish)")

        a.switchCrew(to: E2E.crewA)
        a.expect(a.photoCard(caption: E2E.caption), timeout: 30, "my photo in Lab Rats' feed")
        a.screenshot("lab-rats-feed")

        a.switchCrew(to: E2E.crewB)
        a.expect(a.element("feed.quietWeek"), timeout: 15, "Roomies' empty feed")
        XCTAssertFalse(a.photoCard(caption: E2E.caption).exists, "The photo must not be in Roomies")
        a.screenshot("roomies-feed")
    }

    // MARK: 4. B reacts and comments

    @MainActor
    func test4_B_reactAndComment() {
        prepare()
        let b = TendanceApp(self, step: "4-B")
        b.launch()
        b.dismissRecapIfShown()
        b.openFeed()
        b.expect(b.app.navigationBars[E2E.crewA], "Lab Rats' feed")
        b.expect(b.photoCard(caption: E2E.caption), timeout: 60, "Ana's photo in Lab Rats")
        b.screenshot("sees-ana-photo")

        b.reveal(b.element("feed.addReaction"), "Add a reaction").tap()
        b.expect(b.element("feed.react.\(E2E.reaction)"), timeout: 10, "the reaction palette").tap()
        b.expect(b.element("feed.reactionChip", containing: E2E.reaction), timeout: 20, "my reaction on the photo")

        b.reveal(b.element("feed.comments"), "the comment pill").tap()
        let field = b.expect(b.element("comments.field"), "the comment field")
        if !field.hasKeyboardFocus { field.tap() }
        field.typeText(E2E.comment)
        b.expect(b.element("comments.send"), "Send comment").tap()
        b.expect(b.element("comments.text", containing: E2E.comment), timeout: 20, "my comment in the thread")
        b.screenshot("commented")
        b.element("comments.done").tap()
        b.expect(b.element("feed.commentPreview", containing: E2E.comment), timeout: 15, "my comment under the photo")
        b.screenshot("feed-after")
    }

    // MARK: 5. A sees the comment; Roomies sees the class, not the photo

    @MainActor
    func test5_A_seesCommentAndRoomiesAttendance() {
        prepare()
        let a = TendanceApp(self, step: "5-A")
        a.launch()
        a.dismissRecapIfShown()
        a.openFeed()
        a.switchCrew(to: E2E.crewA)
        a.expect(a.photoCard(caption: E2E.caption), timeout: 30, "my photo in Lab Rats")
        a.expect(a.element("feed.commentPreview", containing: E2E.comment), timeout: 60, "Ben's comment under my photo")
        a.expect(a.element("feed.reactionChip", containing: E2E.reaction), timeout: 30, "Ben's reaction")
        a.screenshot("lab-rats-comment")

        a.switchCrew(to: E2E.crewB)
        a.expect(a.element("feed.quietWeek"), timeout: 15, "Roomies' feed with no photo")
        XCTAssertFalse(a.photoCard(caption: E2E.caption).exists, "The photo must not be in Roomies")
        a.screenshot("roomies-no-photo")

        // A class counts once its photo window (until 5 min after the end) has closed. Relaunch
        // until Home lists it; Roomies is still the Crew on screen.
        let deadline = Date().addingTimeInterval(9 * 60)
        var attended = false
        while Date() < deadline {
            a.openTab("Home")
            let row = a.element("session.class", containing: E2E.className)
            if row.waitForExistence(timeout: 5) || revealIfPresent(a, row) {
                attended = a.sessionStatus(E2E.className, "Verified").exists
                if attended { break }
            }
            Thread.sleep(forTimeInterval: 30)
            a.relaunch()
            a.dismissRecapIfShown()
        }
        XCTAssertTrue(attended, "\(E2E.className) never showed as attended (Verified) on Home in Roomies")
        a.screenshot("roomies-home-attended")
        // Leave the app open a moment so the summaries reach the emulator before the script checks them.
        Thread.sleep(forTimeInterval: 10)
    }

    /// Recent sessions is at the bottom of Home: scroll down a few times looking for the row.
    @MainActor
    private func revealIfPresent(_ a: TendanceApp, _ element: XCUIElement) -> Bool {
        for _ in 0..<6 {
            if element.exists { return true }
            a.app.swipeUp(velocity: .slow)
        }
        return element.exists
    }
}
