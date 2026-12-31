import XCTest

/// A picture of every main screen with fake data, for a person to look at (scripts/e2e/run-screenshots.sh
/// runs one look, on a freshly installed app; light and dark are two jobs). It goes on after a screen it
/// couldn't open, and fails at the end; the names say where each picture is from.
///
/// The switches in Me → Settings → Debug settings ("Look at every state") are set for one launch at a time.
final class ScreenTourTests: XCTestCase {
    // The script sets the phone's look before each: setting it from here (XCUIDevice.appearance) did nothing.
    @MainActor func testTour_light() { tour("light", isDark: false) }
    @MainActor func testTour_dark() { tour("dark", isDark: true) }

    @MainActor
    private func tour(_ name: String, isDark: Bool) {
        continueAfterFailure = true
        let t = TendanceApp(self, step: name)

        // Test mode counts test classes, and Settings keeps the test screens in sight while they count. A normal
        // person's don't, so not in this launch either. Fresh app: no test class is saved yet (`camera` adds one).
        open(t, home: "newPhoto", settings: ["debug.countTestClasses": "<false/>"])
        t.skipSetup()
        t.closeNewBadgeIfShown(wait: 10)
        homeScreens(t)
        swiping(t)
        stories(t)
        board(t)
        me(t)
        t.openTab("Me")
        XCTAssertEqual(t.isScreenDark, isDark, "Me should be \(isDark ? "dark" : "light"): these pictures show the wrong look")
        settings(t)
        timetable(t)

        open(t, home: "recap")
        recap(t)
        open(t, home: "caughtUp")
        t.see(t.element("home.title"), "Home, all caught up")
        XCTAssertFalse(t.reading(" new photo", as: .button).exists, "Every photo has been seen")
        t.screenshot("home-all-caught-up")

        open(t, home: "recap", settings: ["debug.fakeSemesterOver": "<true/>"])
        yearbook(t)

        open(t, home: "newPhoto", settings: ["debug.fakeUnsureClass": "<true/>"])
        t.openTab("Me")
        t.tap(t.reading("were you there?", as: .button), "the class with a question mark on Me")
        t.see(t.button("I was there"), "Were you there?")
        t.screenshot("me-class-were-you-there")
        unanswered(t)

        open(t, home: "newPhoto", settings: ["debug.fakeCrewCount": "<integer>10</integer>"])
        t.screenshot("home-ten-crews")
        t.openCrewList()
        t.screenshot("home-ten-crews-list")

        sittingOut(t)
        yourCrews(t)
        firstDay(t)
        camera(t)
        joining(t)
    }

    /// A class missed because there was no photo and no answer. It takes a day to become one, so not every week has
    /// it: from the months. The month before first: this one may only have misses from today or yesterday.
    @MainActor
    private func unanswered(_ t: TendanceApp) {
        open(t, home: "newPhoto", settings: ["debug.fakeUnansweredClasses": "<true/>"])
        t.openTab("Me")
        t.tap(t.button("Month"), "Month")
        t.see(t.reading("Only you see this"), "the month")
        t.tap(t.button("Previous month"), "the arrow to the month before")
        let day = t.app.buttons.matching(NSPredicate(format: "label CONTAINS 'missed'")).firstMatch
        if !day.waitForExistence(timeout: 5) { t.tap(t.button("Next month"), "the arrow back to this month") }
        t.tap(day, "a day with a missed class")
        let why = t.reading("no answer by")
        // A day with one class opens its card by itself.
        if !why.waitForExistence(timeout: 5) { t.tap(t.frontButton("✕ Missed"), "the missed class") }
        t.see(t.reading("no answer by", "Location saw you there for 12 of"), "why it counts as missed, with the minutes")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("me-class-missed-no-answer")
    }

    /// A friend whose app hasn't run for 35 days: on the Crew page and on the bet.
    @MainActor
    private func sittingOut(_ t: TendanceApp) {
        open(t, home: "newPhoto", settings: ["debug.fakeFriendAway": "<true/>"])
        t.openTab("Crew")
        t.pickCrew("Front Row Club")
        t.see(t.boardRow("Casey"), "Casey on the Crew page")
        XCTAssertTrue(t.boardRow("Casey").label.hasPrefix("No place yet"), "The Crew page says “\(t.boardRow("Casey").label)”")
        t.screenshot("board-sits-out")
        t.tap(t.boardRow("Casey"), "Casey on the Crew page")
        t.see(t.reading("for 35 days", "sits out"), "why Casey has no place, on Casey's page")
        t.screenshot("friend-page-sits-out")
        t.scrollToTop()
        t.tap(t.button("Back"), "Back to the Crew page")
        t.scrollToTop()
        t.openBet("The bet")
        t.see(t.reading("Casey sits out: their app"), "why Casey sits out, on the bet")
        t.screenshot("bet-sits-out")
    }

    /// Settings → Your Crews as someone who made the Crew sees it, with its questions; then being taken out of one.
    /// Only looked at: nothing is left, removed or changed.
    @MainActor
    private func yourCrews(_ t: TendanceApp) {
        t.launch(also: ["-uitest-crew-page"], settings: ["debug.fakeHomeState": "newPhoto"])
        t.openYourCrews()
        t.screenshot("your-crews")
        t.tap(t.button("Change invite code"), "Change invite code")
        question(t, "Change the invite code?", "change-code-question", answer: "Cancel")
        t.see(t.button("Leave this Crew"), "Leave this Crew, under the last member")
        t.screenshot("your-crews-members")
        t.tap(t.button("Remove Ben"), "Remove, next to Ben")
        question(t, "Remove Ben?", "remove-question", answer: "Cancel")
        t.tap(t.button("Leave this Crew"), "Leave this Crew")
        question(t, "Leave Lab Rats?", "leave-question", answer: "Stay")

        t.launch(also: ["-uitest-removed"], settings: ["debug.fakeHomeState": "newPhoto"])
        question(t, "no longer in Lab Rats", "removed-notice", answer: "Keep them there")
    }

    /// One of iOS's own alerts: a picture, then this answer.
    @MainActor
    private func question(_ t: TendanceApp, _ title: String, _ picture: String, answer: String) {
        let alert = t.app.alerts.firstMatch
        guard t.see(alert, title).exists else { return }
        XCTAssertTrue(alert.label.contains(title), "The alert says “\(alert.label)”, not “\(title)”")
        Thread.sleep(forTimeInterval: 1)   // it springs in
        t.screenshot(picture)
        t.tap(alert.buttons[answer].firstMatch, answer)
        t.seeGone(alert, title)
    }

    /// Home and Me with nothing in them yet: one next step each.
    @MainActor
    private func firstDay(_ t: TendanceApp) {
        for (state, words) in [("firstClasses", "Add my classes"), ("firstInvite", "is just you. Invite someone")] {
            open(t, home: state)
            t.see(t.element("home.empty"), "Home on the first day, \(state)")
            let step = t.see(t.element("home.step"), "the next step on the first day, \(state)")
            XCTAssertTrue(step.label.contains(words), "The next step is “\(step.label)”")
            t.screenshot("first-day-\(state)")
        }
        open(t, home: "firstPhoto")
        t.see(t.element("home.empty"), "Home on the first day, without a photo")
        XCTAssertFalse(t.element("home.step").exists, "Nothing to tap until the class is on")
        t.screenshot("first-day-firstPhoto")
        open(t, home: "firstPhoto", settings: ["debug.fakeCrewCount": "<integer>10</integer>"])
        t.see(t.element("home.empty"), "Home on the first day with ten Crews")
        t.screenshot("first-day-ten-crews")

        open(t, home: "firstClasses")
        t.openTab("Me")
        t.see(t.element("me.emptyWeek"), "Me on the first day")
        XCTAssertFalse(t.element("me.badges").exists, "No badges on the first day")
        t.screenshot("first-day-me")
        t.tap(t.element("me.addClasses"), "Add my classes, on Me")
        t.see(t.reading("Bring in your timetable"), "the ways to bring in a timetable, not Settings")
        t.tapAway(t.button("Close"), "Close, on the timetable screens")
    }

    /// Welcome, invite and join, with a made-up server behind them. For one launch at a time setup isn't done.
    @MainActor
    private func joining(_ t: TendanceApp) {
        func openWelcome() {
            t.launch(madeUpCrews: true, settings: ["setup.done": "<false/>"])
            t.see(t.element("welcome.title"), "the welcome")
        }
        openWelcome()
        t.screenshot("join-welcome")
        t.tap(t.element("welcome.code"), "I have a code")
        t.see(t.element("join.paste"), "Paste it")
        t.screenshot("join-code-empty")
        t.typeCode("ZZZZZZ")
        t.see(t.reading("No Crew has that code"), "that the code is wrong")
        t.screenshot("join-code-wrong")
        t.type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6), into: t.element("crews.joinCode"), "the code field")
        t.type("K7M4QX", into: t.element("crews.joinCode"), "the code field")
        t.see(t.element("crews.join"), "Find my seat")
        t.screenshot("join-code")
        t.tap(t.element("crews.join"), "Find my seat")
        t.see(t.element("crews.name"), "Who's sitting here")
        t.screenshot("join-your-picture")
        t.tapAway(t.element("join.takePicture"), "Take my picture")
        t.see(.person, atLeast: 0.02)
        Thread.sleep(forTimeInterval: 1)   // it drops in
        t.screenshot("join-your-picture-taken")
        t.type("Ana", into: t.element("crews.name"), hold: TendanceApp.slowTap, "the name field")
        t.screenshot("join-your-picture-typing")
        t.element("crews.name").typeText("\n")
        t.seeTakesSlowTaps(t.element("crews.name"), "the name field")
        t.seeTakesTapsAround(t.element("crews.name"), "the name field")
        t.tapAway(t.element("join.sitDown"), "Sit down")
        t.see(t.element("join.youAreIn"), "You're in")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("join-you-are-in")

        openWelcome()
        t.tap(t.element("welcome.start"), "Start a crew")
        t.see(t.element("crews.newCrewName"), "Name your crew")
        t.screenshot("join-name-crew")
        t.type("Lab Rats\n", into: t.element("crews.newCrewName"), "the Crew name field")
        // The app has a picture now, and the stand-in server a name: straight to the seats.
        t.tapAway(t.element("crews.create"), "Next")
        t.see(t.element("join.seats"), "the seats")
        t.screenshot("join-save-seats")
        t.tap(t.element("join.sendInvite"), "Send the invite")
        Thread.sleep(forTimeInterval: 4)
        t.screenshot("join-send-invite")
        openWelcome()   // it goes on at the welcome: nobody is really in that Crew
        t.tap(t.element("welcome.start"), "Start a crew")
        t.type("Lab Rats\n", into: t.element("crews.newCrewName"), "the Crew name field")
        t.tapAway(t.element("crews.create"), "Next")
        t.tap(t.element("join.copyCode"), "the code, to copy it")
        t.see(t.reading("3 seats taken"), "two friends who joined")
        t.screenshot("join-save-seats-sent")
    }

    /// Starts the app again with these switches.
    @MainActor
    private func open(_ t: TendanceApp, home: String, classInProgress: Bool = false, settings: [String: String] = [:]) {
        t.launch(classInProgress: classInProgress, settings: settings.merging(["debug.fakeHomeState": home]) { a, _ in a })
    }

    // MARK: The screens

    @MainActor
    private func homeScreens(_ t: TendanceApp) {
        t.see(t.element("home.title"), "Home")
        t.see(t.element("home.photo"), "the photo on Home")
        Thread.sleep(forTimeInterval: 2)
        t.screenshot("home")
        t.scrollToEnd()
        t.screenshot("home-end")
        t.scrollToTop()
        t.pickCrew("Lab Rats")
        t.screenshot("home-other-crew")
    }

    /// Home, the Crew, Me and all the way back. Stops at the first swipe that doesn't get where it should.
    /// The Crew stays the one picked on Home: only the list changes it.
    @MainActor
    private func swipeThroughThePages(_ t: TendanceApp) -> Bool {
        func shows(_ name: String) -> Bool {
            t.waitForPage("\(name) should be the Crew shown") { t.crewName.exists && t.crewName.label.hasPrefix(name) }
        }
        // Lab Rats was picked on Home before.
        guard t.swipe(next: true, to: "crew"), shows("Lab Rats") else { return false }
        t.screenshot("swipe-crew")
        guard t.swipe(next: true, to: "me") else { return false }
        t.screenshot("swipe-me")
        XCTAssertFalse(t.element("crews.switcher").exists, "Home and the Crew page must be gone while Me is on screen, for VoiceOver too")
        guard t.swipe(next: false, to: "crew"), shows("Lab Rats"), t.swipe(next: false, to: "home") else { return false }
        t.screenshot("swipe-back-home")
        return true
    }

    /// A tap changes the photo; a finger that goes sideways, all the way or back again, doesn't.
    @MainActor
    private func tapThroughStories(_ t: TendanceApp) {
        XCTAssertFalse(t.element("home.title").exists, "Home must be gone behind Stories")
        let first = t.storyPlace
        XCTAssertNotEqual(first, "", "Stories should say which photo is on")
        t.drag(from: CGVector(dx: 0.6, dy: 0.5), to: CGVector(dx: 0.4, dy: 0.5), velocity: .slow)
        t.drag(from: CGVector(dx: 0.9, dy: 0.66), to: CGVector(dx: 0.1, dy: 0.66))
        t.drag(from: CGVector(dx: 0.1, dy: 0.66), to: CGVector(dx: 0.9, dy: 0.66))
        XCTAssertFalse(t.element("tab.home").exists, "No swipe sideways leaves Stories")
        XCTAssertEqual(t.storyPlace, first, "A swipe must never change the photo")
        t.drag(from: CGVector(dx: 0.6, dy: 0.6), to: CGVector(dx: 0.6, dy: 0.45))
        t.drag(from: CGVector(dx: 0.8, dy: 0.6), to: CGVector(dx: 0.6, dy: 0.5))
        XCTAssertEqual(t.storyPlace, first, "Nor a drag up or slanting")
        t.element("stories.next").tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertNotEqual(t.storyPlace, first, "A tap on the right is the next photo")
        t.element("stories.back").tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(t.storyPlace, first, "A tap on the left is the last one")
    }

    /// With a finger: the pages, then the photos from Home and from a friend's page, and down again.
    @MainActor
    private func swiping(_ t: TendanceApp) {
        // One that goes wrong is reported once; the tour goes on from Home.
        if !swipeThroughThePages(t) { t.openTab("Home") }
        t.scrollToTop()

        // The photo on Home opens Stories at that photo: "2 new photos. Jo, BIO 201, 5 min ago. “…”".
        let photo = t.see(t.element("home.photo"), "the photo on Home")
        let parts = photo.label.components(separatedBy: ". ")
        let words = parts[0].contains(" new photo") && parts.count > 1 ? parts[1] : parts[0]
        let start = words.components(separatedBy: ", ").prefix(2).joined(separator: ", ")
        t.openPhotos(with: photo, "the photo on Home")
        t.see(t.element("feed.comments"), "Stories, from the photo on Home")
        t.see(t.reading(start), "Stories at the photo that was tapped, \(start)")
        tapThroughStories(t)
        t.closePhotos()

        t.openPhotos()
        t.drag(from: CGVector(dx: 0.5, dy: 0.4), to: CGVector(dx: 0.5, dy: 0.46), velocity: .slow)
        XCTAssertTrue(t.element("feed.comments").exists, "Let go early, Stories stay")
        t.drag(from: CGVector(dx: 0.5, dy: 0.35), to: CGVector(dx: 0.5, dy: 0.8))
        t.seeGone(t.element("feed.comments"), "Stories, dragged down")
        t.seePicked(t.element("tab.home"), "Dragged down, Stories go back to Home")
        t.screenshot("stories-dragged-down")

        // Opened somewhere else, they go back there: the page of the friend whose photo was on Home.
        let friend = start.components(separatedBy: ", ")[0]
        t.openTab("Crew")
        t.tap(t.boardRow(friend), "\(friend) on the Crew page")
        t.openPhotos(with: t.reading("went, with a photo", as: .button), "a photo on \(friend)'s page")
        t.see(t.reading("\(friend), "), "\(friend)'s photo")
        t.drag(from: CGVector(dx: 0.5, dy: 0.35), to: CGVector(dx: 0.5, dy: 0.8))
        t.seeGone(t.element("feed.comments"), "Stories, dragged down again")
        t.seePicked(t.element("tab.crew"), "Dragged down, Stories go back to the Crew page")
        t.see(t.reading("went, with a photo", as: .button), "\(friend)'s page, where I was")
        t.scrollToTop()
        t.tap(t.button("Back"), "Back to the Crew page")
        t.openTab("Home")
        t.scrollToTop()
    }

    @MainActor
    private func stories(_ t: TendanceApp) {
        t.openPhotos()
        t.see(t.element("feed.comments"), "Stories")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("stories")
        t.tap(t.element("feed.comments"), "the comments")
        t.see(t.element("comments.field"), "Comments")
        t.screenshot("comments")
        t.type("Nice one, save me a seat", into: t.element("comments.field"), "the comment field")
        t.screenshot("comments-typing")
        t.tap(t.element("comments.send"), "Send")
        t.see(t.reading("You’ve commented"), "that I commented")
        t.screenshot("comments-posted")
        t.tap(t.element("comments.done"), "the comments' close button")
        // Every second photo or so has a song.
        for _ in 0..<6 where !t.element("song.note").waitForExistence(timeout: 2) { t.element("stories.next").tap() }
        t.tap(t.element("song.note"), "the note on a photo with a song")
        t.see(t.element("song.link"), "the song, with the way to Apple Music")
        t.screenshot("stories-song")
        let place = t.storyPlace
        t.tap(t.element("song.sound"), "the song's sound button")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(t.storyPlace, place, "The sound button must not change the photo")
        t.screenshot("stories-song-sound-tapped")
        t.tap(t.element("song.sound"), "the song's sound button again")

        // After the last photo they offer the other Crew, and go on there.
        let other = t.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Watch '")).firstMatch
        for _ in 0..<30 where !other.waitForExistence(timeout: 0.7) && t.element("feed.comments").exists { t.element("stories.next").tap() }
        t.see(other, above: false, "the other Crew, after the last photo")
        t.screenshot("stories-end")
        t.tap(other, above: false, "the other Crew's photos")
        t.see(t.element("feed.comments"), "the other Crew's photos")
        t.closePhotos()
    }

    @MainActor
    private func board(_ t: TendanceApp) {
        t.openTab("Crew")
        t.pickCrew("Lab Rats")
        t.see(t.boardRow("Jo"), "the Crew page")
        t.screenshot("board-lab-rats")
        t.pickCrew("Front Row Club")
        t.screenshot("board")
        t.scrollToEnd()
        t.screenshot("board-end")
        t.scrollToTop()
        let friend = t.app.buttons.matching(NSPredicate(format: "(label BEGINSWITH 'Number' OR label BEGINSWITH 'No place yet') AND NOT label CONTAINS ', You'")).firstMatch
        t.tap(friend, "a friend on the Crew page")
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
        t.tap(t.button("Back"), "Back to the Crew page")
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
        // Every class opens the same kind of card. Which ones there are depends on the day.
        for (words, name) in [(", went", "went"), (", missed", "missed"), ("off this week", "off")] {
            let square = t.app.buttons.matching(NSPredicate(format: "identifier == 'me.class' AND label ENDSWITH %@", words)).firstMatch
            guard square.waitForExistence(timeout: 2) else { continue }
            t.tap(square, "a class: \(name)")
            t.seePicked(square, "The class with the card should be the picked one")
            t.screenshot("me-class-\(name)")
            t.tap(square, "the class again, to close its card")
        }
        // Early in the week there may be none yet.
        let mine = t.reading("went, with a photo")
        if mine.waitForExistence(timeout: 3) {
            t.tap(mine, "a class with my photo")
            t.see(t.element("me.class.photo"), "my photo, on the class's card")
            t.screenshot("me-class-photo")
            t.tap(t.element("me.class.photo"), "my photo, on the class's card")
            let delete = t.element("photo.delete")
            t.see(delete, "Delete from Crews, on my photo")
            t.screenshot("me-photo")
            t.tap(delete, "Delete from Crews")
            let question = t.app.alerts.firstMatch
            t.see(question, "the question before deleting")
            t.screenshot("me-photo-delete-question")
            t.tap(question.buttons["Cancel"].firstMatch, "Cancel")
            t.tap(t.button("Close"), "the photo's close button")
            t.tap(mine, "the class again, to close its card")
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
        t.tap(t.element("settings.season"), "Season")
        t.see(t.app.navigationBars["Season"], "the season's page")
        t.screenshot("season")
        t.scrollToEnd()
        t.screenshot("season-end")
        t.back(from: "the season's page")
        t.see(t.reading("Class reminders"), "Settings again")
        t.scrollToEnd()
        t.screenshot("settings-end")
        XCTAssertFalse(t.reading("Debug settings").exists, "The test screens should be out of the way")
        t.see(t.element("settings.version"), "the version").press(forDuration: 3)
        t.scrollToEnd()
        t.see(t.reading("Debug settings", as: .button), "the test screens, after holding the version")
        t.screenshot("settings-test-screens")
        t.see(t.element("settings.version"), "the version").press(forDuration: 3)
        t.seeGone(t.reading("Debug settings"), "the test screens, after holding the version again")
        t.scrollToTop()
        t.tap(t.reading("Timetable", as: .button), "Timetable")
        t.see(t.app.navigationBars["Timetable"], "the timetable")
        t.screenshot("timetable-empty")
    }

    /// From the empty timetable: brings in the made-up one the script put in the phone's photos
    /// (scripts/e2e/made-up-timetable.png), then a class's editor and the other ways to bring classes in.
    @MainActor
    private func timetable(_ t: TendanceApp) {
        t.tap(t.button("Bring in your timetable"), "Bring in your timetable")
        let screenshot = t.see(t.reading("Use a screenshot"), "the ways to bring in a timetable")
        t.screenshot("timetable-import")
        if screenshot.exists { screenshot.tap() }
        if pickNewestPhoto(t), t.reading("We found").waitForExistence(timeout: 60) {
            t.screenshot("timetable-import-check")
            // The room in the picture looks like a course code, so it asks.
            if t.reading("Which one is the class?").exists { t.tap(t.button("STAT 230"), "STAT 230") }
            t.tap(t.button("Every 2 weeks"), "every 2 weeks, for the lab")
            t.see(t.reading("Next one is on"), "which week the lab is on")
            t.screenshot("timetable-import-check-lab")
            let setLastDay = t.see(t.button("Last day: set the day"), "Last day: set the day")
            Thread.sleep(forTimeInterval: 2)   // surely done scrolling
            print("Set the day is at \(setLastDay.frame)")
            setLastDay.tap()
            if !t.button("Use this day").waitForExistence(timeout: 5) {
                t.screenshot("set-the-day-did-nothing")
                XCTFail("Tapping Set the day did nothing the first time")
                setLastDay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            t.see(t.button("Use this day"), "Use this day")
            t.screenshot("timetable-import-check-last-day")
            let nextMonth = t.button("Next Month")
            if nextMonth.exists, nextMonth.isHittable { nextMonth.tap() }
            let day = t.app.datePickers.buttons.matching(NSPredicate(format: "label CONTAINS ' 15'")).firstMatch
            if day.waitForExistence(timeout: 3), day.isHittable { day.tap() }
            t.tap(t.button("Use this day"), "Use this day")
            t.screenshot("timetable-import-check-done")
            t.tap(t.button("Looks right"), "Looks right")
            // The first classes: now the question about reminders.
            t.see(t.element("reminders.turnOn"), "Turn on reminders, after the first classes")
            t.screenshot("reminders")
            t.tapAway(t.element("reminders.notNow"), "Not now, for the reminders")
        } else {
            t.screenshot("FAILED-timetable-from-a-screenshot")
            XCTFail("No classes from the screenshot")
            t.launch()   // out of the photo picker
            t.openTab("Me")
            t.tap(t.element("me.settings"), "the Settings button on Me")
            t.tap(t.reading("Timetable", as: .button), "Timetable")
        }

        let bio = t.reading("BIO 201", as: .button)
        t.see(bio, "BIO 201 in the timetable")
        t.screenshot("timetable")
        let addBreak = t.reading("Add a break", as: .button)
        t.tap(addBreak, "Add a break")
        t.see(t.app.navigationBars["Add a break"], "the break")
        t.screenshot("timetable-break")
        t.tap(t.button("Take these days off"), "Take these days off")
        t.see(t.button("Undo"), "the break in the timetable")
        t.screenshot("timetable-with-break")
        t.tap(t.button("Undo"), "Undo, for the break")
        t.seeGone(t.button("Undo"), "the break")
        t.scrollUp(to: bio)   // the timetable is a sheet
        t.tap(bio, "BIO 201")
        if t.see(t.app.navigationBars["Edit class"], "the class's editor").exists {
            t.screenshot("class-editor")
            t.scrollToEnd()
            t.screenshot("class-editor-end")
            t.tap(t.frontButton("Pick the exact days"), "Pick the exact days")
            if t.see(t.reading("Tap your"), "the month to tap days in").exists {
                t.screenshot("class-editor-exact-days")
                t.back(from: "the exact days")
            }
            t.back(from: "the class's editor")
        }

        // Without it the timetable isn't open, and nothing below can be: on to the next part of the tour.
        let more = t.button("Bring in more classes")
        guard t.see(more, "Bring in more classes").exists else { return }
        t.tap(more, "Bring in more classes")
        t.tap(t.reading("Google Calendar", as: .button), "Google Calendar")
        // The phone is new, so iOS always asks. Without a yes the pages below can't be right: on to the next part.
        guard t.allow("Allow Full Access", picture: "timetable-import-calendar-question", "the question about my calendars") else { return }
        // This phone only has Apple's own calendars: never shown as Google's.
        t.see(t.reading("find a Google account"), timeout: 60, "that no Google account was found")
        t.screenshot("timetable-import-google")
        t.back(from: "Google Calendar")
        t.tap(t.reading("Apple Calendar", as: .button), "Apple Calendar")
        t.see(t.reading("Which events are classes?"), "my calendars")
        t.screenshot("timetable-import-apple-calendar")
        t.back(from: "Apple Calendar")
        t.tap(t.reading("Type them in", as: .button), "Type them in")
        t.see(t.app.navigationBars["Add class"], "a new class")
        t.screenshot("timetable-type-in")
        t.tap(t.button("Tuesday"), "Tuesday")
        t.tap(t.button("Friday"), "Friday")
        t.tap(t.button("Different time on one day"), "Different time on one day")
        t.tap(t.button("On Friday"), "On Friday, in the menu")
        t.see(t.button("Friday: same as the other days"), "a time of its own for Friday")
        t.screenshot("timetable-different-day")
    }

    /// The system's photo picker is another process, but its pictures are in the tree. The phone's own
    /// sample pictures are years old and say which year; the script's is from now and doesn't.
    @MainActor
    private func pickNewestPhoto(_ t: TendanceApp) -> Bool {
        let photos = t.app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'"))
        guard photos.firstMatch.waitForExistence(timeout: 40) else { return false }
        Thread.sleep(forTimeInterval: 2)
        let all = photos.allElementsBoundByIndex
        print("Pictures in the picker: \(all.map(\.label))")
        guard let mine = all.first(where: { $0.label.range(of: #"\b\d{4}\b"#, options: .regularExpression) == nil }) ?? all.first
        else { return false }
        mine.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    @MainActor
    private func recap(_ t: TendanceApp) {
        t.see(t.element("home.recap"), "last week's recap on Home")
        t.screenshot("home-recap")
        // Under a recap that waits, this week's photos are a button in the corner. Closed, the recap still waits.
        t.openPhotos(with: t.element("home.photos"), "the photos, from the corner of the recap")
        t.closePhotos()
        t.see(t.element("home.recap"), "the recap, still waiting")
        // The recap of a Crew that isn't on screen: its name and the list say so, and picking it shows it.
        let shown = t.crewName.label.contains("Lab Rats") ? "Lab Rats" : "Front Row Club"
        let other = shown == "Lab Rats" ? "Front Row Club" : "Lab Rats"
        t.openCrewList()
        XCTAssertTrue(t.element("crews.pick.\(other)").label.contains("Last week’s recap"),
                      "The list says “\(t.element("crews.pick.\(other)").label)”")
        t.screenshot("home-recap-crew-list")
        t.tap(t.element("crews.pick.\(other)"), above: false, "\(other) in the list of Crews")
        t.seeCrew(other)
        t.see(t.element("home.recap"), "the recap of \(other) on Home")
        t.pickCrew(shown)
        t.element("home.recap").tap()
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
        t.see(t.button("See the Crew"), "the weekly page")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("recap-weekly-page")
        t.scrollToEnd()
        t.screenshot("recap-weekly-page-end")
        t.tap(t.button("Close"), "the weekly page's close button")

        // Again, and from its end to the Crew page: it closes and the tab changes in one step.
        t.scrollToTop()
        t.tap(t.element("home.recap"), "last week's recap on Home, again")
        for _ in 0..<8 where !page.waitForExistence(timeout: 2) { next.tap() }
        t.tap(page, "the weekly page's button")
        t.tap(t.button("See the Crew"), "See the Crew")
        t.seeGone(t.button("See the Crew"), "the recap, after See the Crew")
        XCTAssertTrue(t.element("tab.crew").isSelected, "It should be on the Crew page")
        let me = t.app.buttons.matching(NSPredicate(format: "(label BEGINSWITH 'Number' OR label BEGINSWITH 'No place yet') AND label CONTAINS ', You,'")).firstMatch
        t.see(me, "my row on the Crew page")
        t.screenshot("board-from-the-recap")
    }

    /// At the end of a semester: from Me, page by page, and the button on the last weekly page.
    @MainActor
    private func yearbook(_ t: TendanceApp) {
        t.openTab("Me")
        let row = t.reading("Lab Rats", "Class of", as: .button)
        t.see(row, "the yearbooks on Me")
        t.screenshot("me-yearbooks")
        t.tap(row, "Lab Rats' yearbook")
        t.see(t.button("Open it"), above: false, "the yearbook's cover")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("yearbook-1-cover")
        t.tap(t.button("Open it"), above: false, "Open it")
        for (page, words) in [("2-awards", "Class awards"), ("3-you", "classes you showed up to"), ("4-every-class", "Every class Alex went to")] {
            t.see(t.reading(words), above: false, "the yearbook's page with \(words)")
            t.see(t.button("Share this page"), above: false, "Share this page")
            Thread.sleep(forTimeInterval: 2)
            t.screenshot("yearbook-\(page)")
            t.scrollToEnd()
            t.screenshot("yearbook-\(page)-end")
            if page != "4-every-class" { t.tap(t.button("Next page"), above: false, "the arrow to the next page") }
        }
        XCTAssertFalse(t.button("Next page").isEnabled, "the last page has no next one")
        t.tap(t.button("Close the yearbook"), above: false, "the yearbook's close button")

        t.openTab("Home")
        t.scrollToTop()
        t.tap(t.element("home.recap"), "last week's recap on Home")
        let page = t.button("This week’s page")
        for _ in 0..<8 where !page.waitForExistence(timeout: 2) { t.button("Next").tap() }
        t.tap(page, "the weekly page's button")
        t.see(t.button("See the yearbook"), above: false, "See the yearbook on the weekly page")
        Thread.sleep(forTimeInterval: 1)
        t.screenshot("weekly-page-with-yearbook")
        t.tap(t.button("See the yearbook"), above: false, "See the yearbook")
        t.see(t.button("Open it"), above: false, "the yearbook from the weekly page")
    }

    /// Searches one, moves its part, and is back on the post screen with it.
    @MainActor
    private func addASong(_ t: TendanceApp) {
        t.tap(t.element("song.add"), "Add a song")
        t.see(t.element("song.field"), "the song search")
        t.screenshot("song-search")
        t.type("song", into: t.element("song.field"), "the song search field")
        t.see(t.element("song.row.Front Row"), "a song that was found")
        t.screenshot("song-results")
        // Apple's line is between the songs and the keyboard, then between the songs and the end of the screen.
        let courtesy = t.see(t.reading("courtesy of iTunes"), above: false, "Apple's line under the songs")
        let keyboard = t.app.keyboards.firstMatch
        if courtesy.exists, keyboard.exists {
            XCTAssertLessThanOrEqual(courtesy.frame.maxY, keyboard.frame.minY + 1, "The keyboard is over Apple's line")
        }
        // A finger on the songs puts the keyboard away. It starts on a song: `scroll` would start on Apple's line,
        // which is just above the keyboard and doesn't scroll.
        let finger = t.element("song.row.Front Row").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        finger.press(forDuration: 0.05, thenDragTo: finger.withOffset(CGVector(dx: 0, dy: -120)), withVelocity: .default, thenHoldForDuration: 0.1)
        t.seeGone(keyboard, timeout: 10, "the keyboard, after a finger moved the songs")
        Thread.sleep(forTimeInterval: 0.6)   // the songs settle in the room the keyboard left
        t.screenshot("song-results-end")
        let last = t.element("song.row.Group Project")
        if t.see(last, "the last song").exists, courtesy.exists {
            XCTAssertLessThanOrEqual(last.frame.maxY, courtesy.frame.minY + 1, "Apple's line is over the last song")
        }
        t.tap(t.element("song.row.Front Row"), "a song that was found")
        t.see(t.element("song.use"), "Use this part")
        XCTAssertFalse(t.button("Later").exists || t.button("Earlier").exists, "The part is moved by dragging, not with buttons")
        // More than half the strip: the part ends up at the end.
        let strip = t.see(t.element("song.part"), "the strip")
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: strip.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)), withVelocity: .default, thenHoldForDuration: 0.1)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(strip.value as? String, "second 15 to second 30 of 30")
        t.screenshot("song-part")
        t.tapAway(t.element("song.use"), "Use this part")
        t.see(t.element("song.remove"), "the chosen song's ✕")
        t.screenshot("camera-post-song")
    }

    @MainActor
    private func camera(_ t: TendanceApp) {
        open(t, home: "newPhoto", classInProgress: true)
        // The camera is on Home itself; the other tabs have the floating button.
        t.openTab("Crew")
        t.see(t.element("home.snap"), above: false, "the Snap button on the Crew page")
        t.screenshot("board-class-is-on")
        t.openTab("Home")
        t.see(t.element("home.camera"), "the camera on Home")
        t.seeGone(t.element("home.snap"), "the Snap button, on Home")
        t.screenshot("home-class-is-on")
        t.takePhoto()
        t.screenshot("camera-post")
        addASong(t)
        t.type("Lab day with the whole crew", into: t.element("camera.caption"), "the caption field")
        t.screenshot("camera-post-typing")
        t.app.typeText("\n")
        t.see(t.element("camera.post"), "Post photo")
        t.screenshot("camera-post-with-caption")

        // Closed without posting: it says where the photo is, and it can still be posted from there.
        t.tap(t.button("Retake photo"), above: false, "back to the camera")
        t.tap(t.button("Close camera"), above: false, "the camera's close button")
        t.seeGone(t.element("camera.shutter"), "the camera")
        t.screenshot("camera-closed-without-posting")
        t.openTab("Me")
        t.tap(t.reading(E2E.className, "went, with a photo"), "the class I just photographed")
        t.tap(t.element("me.class.photo"), "my photo, on the class's card")
        t.see(t.element("photo.post"), "Post to Crews, on my photo")
        t.screenshot("me-photo-not-posted")
        t.tap(t.element("photo.post"), "Post to Crews")
        t.see(t.element("camera.post"), "Post photo, opened from Me")
        t.screenshot("me-photo-post-later")
        t.tapAway(t.element("camera.post"), "Post photo")
        t.see(t.element("photo.delete"), "Delete from Crews, now that they have it")
        t.seeGone(t.element("photo.post"), "Post to Crews, though every Crew has it")
        t.screenshot("me-photo-posted-later")
        t.tap(t.button("Close"), "the photo's close button")
    }
}
