import XCTest

/// The two-phone story (scripts/e2e/run-scenario.sh runs one test per phase, in this order, on
/// simulator A or B; each simulator keeps its app state between phases):
///
/// 1. A: fresh install → welcome → her name → starts "Lab Rats" → classes later; then "Roomies" from Settings,
///    where the app knows her already.
/// 2. B: fresh install → welcome → name Ben → a wrong code, then A's invite code (from the script) → classes later →
///    he's in Lab Rats.
/// 3. A: a class is on (test hook) → Snap → photo with a selfie → caption → posts to Lab Rats only.
///    The app asks about class alerts once: not now. Then writes the Crew's first bet and signs it with a finger.
/// 4. B: sees A's photo on Home and in Stories, reacts and comments; sees on the Crew page that A went, though A's app
///    hasn't been open since step 3; sees A's signature and signs.
/// 5. A: sees B's reaction, comment and signature; in Roomies there is no photo, but the Crew page
///    there says she went.
/// 6. B: opens A's page from the Crew page and sees the class's photo there.
/// 7. A: deletes the photo in Stories; her class still has it on Me. The script then checks Firestore.
/// 8. B: the photo is gone, and the Crew page still says A went.
///
/// The tests are not independent: run them through the script, not all at once.
final class E2EScenarioTests: XCTestCase {
    /// Called first in every test (instead of `setUp`, so everything runs on the main actor).
    @MainActor
    private func prepare() {
        continueAfterFailure = false
        // No system prompt is expected (no classes go into the timetable, Location stays off,
        // the cameras are simulated); if one shows anyway, dismiss it rather than hang.
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for title in ["Don’t Allow", "Don't Allow", "Not Now", "OK", "Allow"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
    }

    // MARK: 1. A sets up and starts two Crews

    @MainActor
    func test1_A_setupAndCreateCrews() {
        prepare()
        let a = TendanceApp(self, step: "1-A")
        a.launch()
        a.see(a.element("welcome.title"), "the welcome")
        a.screenshot("welcome")
        a.type(E2E.studentA + "\n", into: a.element("crews.name"), "the name field")
        a.tapAway(a.element("welcome.start"), "Start a Crew")
        a.startCrew(E2E.crewA)
        a.see(a.element("tab.home"), above: false, "the tab bar after the welcome")
        a.closeNewBadgeIfShown(wait: 10)

        a.openYourCrews()
        XCTAssertFalse(a.element("home.empty").exists, "Home must be gone while Me is on screen, for VoiceOver too")
        a.seeCrewShown(E2E.crewA)
        a.screenshot("invite-code-\(E2E.crewA)")
        a.tap(a.element("crews.start"), "Start a Crew, on Your Crews")
        a.startCrew(E2E.crewB)
        a.seeCrewShown(E2E.crewB)
        a.screenshot("created-\(E2E.crewB)")

        a.openTab("Home")
        a.see(a.element("home.empty"), "Home without photos")
        a.see(a.element("home.step"), "the button for the next step on an empty Home")
        XCTAssertEqual(a.element("home.step").label, "Add my classes", "The classes come first, the invite after them")
        a.screenshot("home-two-new-crews")
    }

    // MARK: 2. B joins Lab Rats

    @MainActor
    func test2_B_joinLabRats() throws {
        prepare()
        let code = try XCTUnwrap(E2E.inviteCode, "The script passes Lab Rats' code as TEST_RUNNER_E2E_INVITE_CODE")
        let b = TendanceApp(self, step: "2-B")
        b.launch()
        b.type(E2E.studentB + "\n", into: b.element("crews.name"), "the name field")
        b.tapAway(b.element("welcome.code"), "I have a code")
        b.seeOnKeyboard(b.element("join.paste"), under: b.element("crews.joinCode"), "Paste it")
        b.screenshot("code-empty")

        b.typeCode("ZZZZZZ")
        b.see(b.reading("No Crew has that code"), timeout: 60, "that the code is wrong")
        b.screenshot("code-wrong")
        b.type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6), into: b.element("crews.joinCode"), "the invite code field")

        b.typeCode(code)
        b.arrive(at: b.element("classes.title"), after: b.element("crews.join"), "When are your classes?")
        b.screenshot("classes")
        b.leaveTimetableForLater()
        b.see(b.element("tab.home"), above: false, "the tab bar after the welcome")
        b.closeNewBadgeIfShown(wait: 10)

        b.openYourCrews()
        b.seeCrewShown(E2E.crewA)
        // Both students are members.
        b.see(b.app.staticTexts[E2E.studentA], "Ana in Lab Rats' members")
        b.screenshot("joined-\(E2E.crewA)-members")
    }

    // MARK: 3. A posts a class photo to Lab Rats only, and starts the bet

    @MainActor
    func test3_A_postPhotoToLabRatsOnly() {
        prepare()
        let a = TendanceApp(self, step: "3-A")
        a.launch(classInProgress: true)
        XCTAssertEqual(a.see(a.element("home.camera"), "the camera on Home while the class is on").label, "Take your photo of \(E2E.className)")
        a.screenshot("home-class-is-on")

        a.takePhoto()
        // Two Crews: "All crews" is on by default. Pick Lab Rats.
        XCTAssertTrue(a.see(a.crewChoice("All crews"), "All crews").isSelected, "All crews should be on by default")
        a.tap(a.crewChoice(E2E.crewA), "the Lab Rats button")
        a.seePicked(a.crewChoice(E2E.crewA), "Lab Rats should now be picked")
        XCTAssertFalse(a.crewChoice(E2E.crewB).isSelected, "Roomies should not be picked")
        XCTAssertFalse(a.crewChoice("All crews").isSelected, "All crews should be off now")
        a.type(E2E.caption + "\n", into: a.element("camera.caption"), "the caption field")
        a.see(a.element("camera.post"), "Post photo, back after typing")
        a.see(a.reading("\(E2E.crewB) will see you went, not the photo"), "the line that says what Roomies sees")
        a.screenshot("post-to-lab-rats-only")
        a.tap(a.element("camera.post"), "Post photo")
        a.seeGone(a.element("camera.post"), "the post screen (Post didn't finish)")
        a.see(a.element("reminders.turnOn"), timeout: 60, "the question about class alerts, after the first photo")
        Thread.sleep(forTimeInterval: 1)   // it slides in
        a.screenshot("alerts-question")
        a.tapAway(a.element("reminders.notNow"), "Not now, for class alerts")
        a.seeGone(a.element("home.camera"), "the camera on Home, now that the class has its photo")

        a.pickCrew(E2E.crewA)
        a.see(a.reading(E2E.caption), "my photo on Home in Lab Rats")
        a.see(.room, atLeast: 0.15)
        a.screenshot("home-lab-rats-my-photo")
        a.pickCrew(E2E.crewB)
        a.see(a.reading("Your photo of \(E2E.className)", "Sent to \(E2E.crewA), not to \(E2E.crewB)"), timeout: 60, "Home in Roomies, which didn't get the photo")
        XCTAssertFalse(a.reading(E2E.caption).exists, "The photo must not be in Roomies")
        a.screenshot("home-roomies-no-photo")

        // The first bet: written and signed in one go.
        a.openTab("Crew")
        a.pickCrew(E2E.crewA)
        a.openBet("No bet yet")
        a.tap(a.button("Write a bet"), "Write a bet")
        XCTAssertEqual(a.see(a.reading("The bet"), "the bet on the paper").value as? String, E2E.bet)
        a.screenshot("write-the-bet")
        a.tap(a.button("Put it to the crew"), "Put it to the crew")
        a.sign(as: E2E.studentA)
        let done = a.see(a.button("Signed. Done"), "Signed")
        a.screenshot("bet-signed")
        done.tap()
        a.see(a.reading("Your signature"), "my signature on the Crew's paper")
        a.see(a.reading("You signed"), "Signed, on the Crew's paper")
        a.screenshot("bet-on-the-paper")
        a.letWritesReachTheServer()
    }

    // MARK: 4. B sees the photo, reacts, comments and signs

    @MainActor
    func test4_B_reactCommentAndSign() {
        prepare()
        let b = TendanceApp(self, step: "4-B")
        b.launch()
        let photo = b.reading(E2E.studentA, E2E.caption, as: .button)
        b.see(photo, timeout: 60, "Ana's photo on Home")
        b.see(.room, atLeast: 0.15)
        b.screenshot("home-sees-ana-photo")

        b.openPhotos(with: photo, "Ana's photo on Home")
        b.see(b.reading(E2E.caption), "Ana's caption in Stories")
        b.see(.room, atLeast: 0.3)
        b.see(.selfie, atLeast: 0.01)
        b.screenshot("stories-ana-photo")

        let fire = b.element("feed.react.\(E2E.reaction)")
        b.tap(fire, "the \(E2E.reaction) button")
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: fire)
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 20), .completed, "My reaction didn't stay")

        b.tap(b.element("feed.comments"), "Comment on Ana's photo")
        b.type(E2E.comment, into: b.element("comments.field"), "the comment field")
        b.screenshot("comment-typing")
        b.tap(b.element("comments.send"), "Send")
        b.see(b.reading("You’ve commented"), "You've commented, instead of the field")
        b.see(b.reading(E2E.comment), "my comment in the list")
        b.see(b.element("feed.reactionChip"), "my reaction with the comments")
        b.screenshot("commented")
        b.tap(b.element("comments.done"), "the comments' close button")
        b.closePhotos()

        // Ana's app hasn't been open since step 3, during her class: the photo alone counts it.
        b.openTab("Crew")
        b.seeCounted(E2E.studentA)
        b.screenshot("board-ana-went")
        b.openBet(E2E.bet)
        b.see(b.reading(E2E.bet), "the bet's words")
        b.see(b.reading("Signed by \(E2E.studentA)"), "Ana's signature")
        b.screenshot("bet-with-ana-signature")
        b.sign(as: E2E.studentB)
        b.see(b.reading("You signed"), "Signed, on the paper")
        b.screenshot("bet-both-signed")
        b.letWritesReachTheServer()
    }

    // MARK: 5. A sees the comment; Roomies sees she went, not the photo

    @MainActor
    func test5_A_seesCommentAndRoomiesAttendance() {
        prepare()
        let a = TendanceApp(self, step: "5-A")
        a.launch()
        a.closeNewBadgeIfShown()
        a.pickCrew(E2E.crewA)
        let photo = a.see(a.reading(E2E.caption, as: .button), "my photo on Home in Lab Rats")
        a.screenshot("home-lab-rats-my-photo-again")
        a.openPhotos(with: photo, "my photo on Home")
        a.see(a.reading(E2E.caption), "my photo in Stories")
        a.see(a.reading("See the comments", "1 comment"), timeout: 60, "Ben's comment, counted under my photo")
        XCTAssertEqual(a.element("feed.react.\(E2E.reaction)").value as? String, "1", "Ben's reaction, counted under my photo")
        a.screenshot("stories-my-photo")
        a.tap(a.element("feed.comments"), "See the comments")
        a.see(a.reading(E2E.comment), timeout: 60, "Ben's comment")
        a.see(a.reading(E2E.reaction, E2E.studentB), "Ben's reaction")
        a.screenshot("ben-comment")
        a.tap(a.element("comments.done"), "the comments' close button")
        a.closePhotos()

        a.openTab("Crew")
        a.openBet(E2E.bet)
        a.see(a.reading("Signed by \(E2E.studentB)"), "Ben's signature")
        a.screenshot("bet-both-signed")
        a.tap(a.button("Back"), "Back to the Crew page")

        // The photo counts the class at once, also in Roomies, which didn't get it.
        a.pickCrew(E2E.crewB)
        let went = a.app.buttons["Number 1, You, 100%"].firstMatch
        a.see(went, timeout: 60, "100% next to my name on the Crew page in Roomies")
        a.screenshot("board-roomies-went")
        a.openTab("Home")
        a.pickCrew(E2E.crewB)
        a.see(a.reading("Your photo of \(E2E.className)", "Sent to \(E2E.crewA), not to \(E2E.crewB)"), timeout: 60, "Home in Roomies, which didn't get the photo")
        XCTAssertFalse(a.reading(E2E.caption).exists, "The photo must not be in Roomies")
        a.screenshot("home-roomies-no-photo")

        a.openTab("Me")
        let square = a.see(a.reading(E2E.className, "went, with a photo"), "the class with its photo on Me")
        a.see(.room, atLeast: 0.3, in: square)
        a.screenshot("me-class-with-photo")
        a.letWritesReachTheServer()
    }

    // MARK: 6. B opens A's page

    @MainActor
    func test6_B_opensAnaPage() {
        prepare()
        let b = TendanceApp(self, step: "6-B")
        b.launch()
        b.openTab("Crew")
        let ana = b.seeCounted(E2E.studentA)
        b.screenshot("board-ana-went")
        b.tap(ana, "Ana's row on the Crew page")
        let square = b.see(b.reading(E2E.className, "went, with a photo"), "the class on Ana's page")
        b.see(.room, atLeast: 0.3, in: square)
        b.screenshot("ana-page")
        b.openPhotos(with: square, "the class's photo on Ana's page")
        b.see(b.reading(E2E.caption), "the photo, opened from Ana's page")
        b.see(.room, atLeast: 0.3)
        b.screenshot("ana-photo-from-her-page")
        b.closePhotos(to: "crew")
        b.see(b.reading(E2E.className, "went, with a photo"), "Ana's page, where I was")
    }

    // MARK: 7. A deletes the photo

    @MainActor
    func test7_A_deletePhoto() {
        prepare()
        let a = TendanceApp(self, step: "7-A")
        a.launch()
        a.closeNewBadgeIfShown()
        // Home remembers Roomies from phase 5. It never got the photo: Home says so, and its photos lead to the Crew
        // that has it (D65).
        a.seeCrew(E2E.crewB)
        a.see(a.reading("Your photo of \(E2E.className)", "Sent to \(E2E.crewA), not to \(E2E.crewB)"), timeout: 60, "Home in Roomies, which has no photos")
        let way = a.see(a.element("home.photos"), timeout: 60, "the way to the photos in Roomies, which has none itself")
        a.screenshot("home-roomies-way-to-photos")
        a.tap(way, "the way to the photos in Roomies")
        a.see(a.reading("No photos in \(E2E.crewB) yet this week"), "the photos of Roomies, which has none")
        a.see(a.reading(E2E.crewA, "Your photo is here"), timeout: 60, "the way to my photo in Lab Rats")
        a.screenshot("stories-roomies-offers-lab-rats")
        a.tap(a.button("Watch \(E2E.crewA)"), "Watch Lab Rats")
        a.see(a.reading(E2E.caption), "my photo in Stories")
        a.screenshot("stories-my-photo")
        a.tap(a.element("stories.delete"), "Delete photo")
        let question = a.app.alerts.firstMatch
        a.see(question, "the question before deleting")
        XCTAssertTrue(a.reading("It disappears from \(E2E.crewA)").exists, "The question should name the Crew that has the photo")
        a.screenshot("delete-photo-question")
        a.tap(question.buttons["Delete"].firstMatch, "Delete")
        a.seeGone(a.reading(E2E.caption), "my photo in Stories, after deleting it")
        a.see(a.reading("No photos yet this week"), "Stories without photos")
        a.screenshot("stories-after-deleting")
        a.tap(a.button("Close"), "Stories' close button")
        a.seePicked(a.element("tab.home"), "Closed without a photo left, they should leave me on Home")
        a.seeCrew(E2E.crewB)
        a.seeGone(a.element("home.photos"), "the way to the photos, with none left in any Crew")

        a.pickCrew(E2E.crewA)
        a.see(a.reading("Your photo of \(E2E.className)", "Saved on this iPhone"), "Home in Lab Rats, which no longer has the photo")
        XCTAssertFalse(a.reading(E2E.caption).exists, "The photo must be gone from Lab Rats")
        a.openTab("Me")
        let square = a.see(a.reading(E2E.className, "went, with a photo"), "the class, still with my own copy")
        a.see(.room, atLeast: 0.3, in: square)
        a.screenshot("me-class-still-with-photo")
        a.letWritesReachTheServer()
    }

    // MARK: 8. B doesn't see it any more

    @MainActor
    func test8_B_photoIsGone() {
        prepare()
        let b = TendanceApp(self, step: "8-B")
        b.launch()
        b.closeNewBadgeIfShown()
        b.seeGone(b.reading(E2E.caption), timeout: 60, "Ana's photo on Home")
        b.screenshot("home-photo-gone")
        b.see(b.element("home.empty"), timeout: 60, "Home without a photo")
        for way in ["home.photo", "home.photos"] { XCTAssertFalse(b.element(way).exists, "No photo is left to open") }
        b.openTab("Crew")
        let ana = b.seeCounted(E2E.studentA)   // still "Number 1, Ana, 100%"
        b.tap(ana, "Ana's row on the Crew page")
        b.see(b.reading(E2E.className, "went"), "the class on Ana's page")
        XCTAssertFalse(b.reading(E2E.className, "with a photo").exists, "Her page must not show the photo")
        b.screenshot("ana-page-without-photo")
    }
}
