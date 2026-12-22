import XCTest

/// A picture of every main screen with fake data, for a person to look at (scripts/e2e/run-screenshots.sh
/// runs it once in light and once in dark mode, each on a freshly installed app). It goes on after a screen
/// it couldn't open, and fails at the end; the names say where each picture is from.
///
/// The switches in Me → Settings → Debug settings ("Look at every state") are set for one launch at a time.
final class ScreenTourTests: XCTestCase {
    @MainActor func testTour_light() { tour("light", .light) }
    @MainActor func testTour_dark() { tour("dark", .dark) }

    @MainActor
    private func tour(_ name: String, _ appearance: XCUIDevice.Appearance) {
        continueAfterFailure = true
        XCUIDevice.shared.appearance = appearance
        let t = TendanceApp(self, step: name)

        open(t, home: "newPhoto")
        t.skipSetup()
        t.closeNewBadgeIfShown(wait: 10)
        homeScreens(t)
        stories(t)
        board(t)
        me(t)
        settings(t)

        open(t, home: "recap")
        recap(t)
        for (state, words) in [("caughtUp", "All caught up"), ("passed", "Just happened")] {
            open(t, home: state)
            t.see(t.reading(words), "Home, \(words)")
            t.screenshot("home-\(words)")
        }

        open(t, home: "newPhoto", settings: ["debug.fakeUnsureClass": "<true/>"])
        t.openTab("Me")
        t.tap(t.reading("were you there?", as: .button), "the class with a question mark on Me")
        t.see(t.button("I was there"), "Were you there?")
        t.screenshot("me-class-were-you-there")

        open(t, home: "newPhoto", settings: ["debug.fakeCrewCount": "<integer>10</integer>"])
        t.screenshot("home-ten-crews")
        t.tap(t.element("crews.switcher"), "the arrow to the list of Crews")
        t.see(t.reading("Your crews"), "the list of Crews")
        t.screenshot("home-ten-crews-list")

        camera(t)
        XCUIDevice.shared.appearance = .light
    }

    /// Starts the app again with these switches.
    @MainActor
    private func open(_ t: TendanceApp, home: String, classInProgress: Bool = false, settings: [String: String] = [:]) {
        t.launch(classInProgress: classInProgress, settings: settings.merging(["debug.fakeHomeState": home]) { a, _ in a })
    }

    // MARK: The screens

    @MainActor
    private func homeScreens(_ t: TendanceApp) {
        t.see(t.element("crews.pick.All"), "Home")
        Thread.sleep(forTimeInterval: 2)
        t.screenshot("home-all")
        t.scrollToEnd()
        t.screenshot("home-all-end")
        t.scrollToTop()
        t.pickCrew("Lab Rats")
        t.screenshot("home-one-crew")
        t.pickCrew("All")
    }

    @MainActor
    private func stories(_ t: TendanceApp) {
        t.openTab("Stories")
        t.see(t.element("feed.comments"), "Stories")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("stories")
        t.tap(t.element("feed.comments"), "the comments")
        t.see(t.element("comments.field"), "Comments")
        t.screenshot("comments")
        t.element("comments.field").tap()
        t.element("comments.field").typeText("Nice one, save me a seat")
        t.screenshot("comments-typing")
        t.tap(t.element("comments.done"), "the comments' close button")
        t.tap(t.element("stories.close"), "Stories' close button")
    }

    @MainActor
    private func board(_ t: TendanceApp) {
        t.openTab("Board")
        t.pickCrew("Lab Rats")
        t.see(t.boardRow("Jo"), "the Board")
        t.screenshot("board-lab-rats")
        t.pickCrew("Front Row Club")
        t.screenshot("board")
        t.scrollToEnd()
        t.screenshot("board-end")
        t.scrollToTop()
        let friend = t.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Number' AND NOT label CONTAINS ', you,'")).firstMatch
        t.tap(friend, "a friend on the Board")
        t.see(t.button("Back"), "a friend's page")
        t.screenshot("friend-page")
        t.scrollToEnd()
        t.screenshot("friend-page-end")
        t.scrollToTop()
        t.tap(t.button("Back"), "Back")
        t.openBet("The bet")
        t.see(t.reading("Signed by"), "the bet")
        t.screenshot("bet")
        t.scrollToEnd()
        t.screenshot("bet-end")
        t.tap(t.button("Change the bet"), "Change the bet")
        t.see(t.button("Put it to the crew"), "the bet's writing screen")
        t.screenshot("bet-write")
        t.tap(t.button("Back"), "Back")
        t.scrollToTop()
        t.tap(t.button("Back"), "Back to the Board")
    }

    @MainActor
    private func me(_ t: TendanceApp) {
        t.openTab("Me")
        t.see(t.button("Month"), "Me")
        t.screenshot("me-week")
        t.scrollToEnd()
        t.screenshot("me-week-end")
        t.scrollToTop()
        // Late in the week every class is over.
        let coming = t.reading("coming up", as: .button)
        if coming.waitForExistence(timeout: 3) {
            t.tap(coming, "a class that's coming up")
            t.see(t.button("It’s not on this week"), "the class's card")
            t.screenshot("me-class-coming-up")
            t.tap(coming, "the class again, to close its card")
        }
        t.tap(t.button("Month"), "Month")
        t.see(t.reading("Only you see this"), "the month")
        t.screenshot("me-month")
        t.tap(t.button("Previous month"), "the arrow to the month before")
        t.screenshot("me-month-before")
        t.tap(t.button("Week"), "Week")
        t.tap(t.element("me.badges"), "my badges")
        t.see(t.reading("Your badges"), "the badge shelf")
        t.screenshot("badge-shelf")
        t.scrollToEnd()
        t.screenshot("badge-shelf-end")
        t.tap(t.button("Back"), "Back to Me")
    }

    @MainActor
    private func settings(_ t: TendanceApp) {
        t.scrollToTop()
        t.tap(t.element("me.settings"), "the Settings button on Me")
        t.see(t.reading("Class reminders"), "Settings")
        t.screenshot("settings")
        t.scrollToEnd()
        t.screenshot("settings-end")
        t.scrollToTop()
        t.tap(t.reading("Timetable", as: .button), "Timetable")
        t.see(t.app.navigationBars["Timetable"], "the timetable")
        t.screenshot("timetable")
    }

    @MainActor
    private func recap(_ t: TendanceApp) {
        t.see(t.reading("recap", "is ready", as: .button), "last week's recap on Home")
        t.screenshot("home-recap")
        t.reading("recap", "is ready", as: .button).tap()
        let page = t.button("This week’s page")
        let next = t.button("Next")
        XCTAssertTrue(next.waitForExistence(timeout: 15) || page.exists, "The recap didn't open")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("recap-first-photo")
        for _ in 0..<8 where !page.exists {
            next.tap()
            Thread.sleep(forTimeInterval: 0.7)
        }
        t.see(page, "the recap's winner")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("recap-winner")
        page.tap()
        t.see(t.button("See the board"), "the weekly page")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("recap-weekly-page")
        t.scrollToEnd()
        t.screenshot("recap-weekly-page-end")
        t.tap(t.button("Close"), "the weekly page's close button")
    }

    @MainActor
    private func camera(_ t: TendanceApp) {
        open(t, home: "newPhoto", classInProgress: true)
        t.see(t.element("home.snap"), above: false, "the Snap button")
        t.screenshot("home-class-is-on")
        t.takePhoto()
        t.screenshot("camera-post")
        t.type("Lab day with the whole crew", into: t.element("camera.caption"), "the caption field")
        t.screenshot("camera-post-typing")
        t.app.typeText("\n")
        t.see(t.element("camera.post"), "Post photo")
        t.screenshot("camera-post-with-caption")
    }
}
