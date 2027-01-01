import XCTest

/// How the end-to-end tests find and touch things in the app: by accessibility identifier where there is
/// one, else by what VoiceOver reads. When a screen changes, this is the file to update.
///
/// Seeing means **on the screen**: `see` scrolls until the thing is inside the screen and above the tab
/// bar (or the keyboard), and fails when it never gets there. Something that only exists in the app's
/// tree, behind the bar or off the edge, doesn't pass.
enum E2E {
    static let crewA = "Lab Rats"
    static let crewB = "Roomies"
    static let studentA = "Ana"
    static let studentB = "Ben"
    static let className = "E2E Lab"   // Debug/UITestHooks.swift
    static let caption = "Lab day with the whole crew"
    static let comment = "Great shot, see you next class"
    static let reaction = "🔥"
    static let bet = "buys everyone coffee"   // the first idea on the writing screen

    private static var env: [String: String] { ProcessInfo.processInfo.environment }
    /// Lab Rats' invite code, read by the CI script from the Firestore emulator
    /// (TEST_RUNNER_E2E_INVITE_CODE).
    static var inviteCode: String? { env["E2E_INVITE_CODE"].flatMap { $0.isEmpty ? nil : $0 } }
    /// Where PNG copies of the screenshots go (TEST_RUNNER_E2E_SCREENSHOT_DIR); they are also
    /// attached to the result bundle.
    static var screenshotDir: String? { env["E2E_SCREENSHOT_DIR"].flatMap { $0.isEmpty ? nil : $0 } }
    /// The time zone the app runs in, where it's afternoon now (TEST_RUNNER_E2E_TIME_ZONE; scripts/e2e/lib.sh).
    static var timeZone: String? { env["E2E_TIME_ZONE"].flatMap { $0.isEmpty ? nil : $0 } }
}

/// The colours of the simulated camera's pictures (`UITestCamera`), to find them on a screenshot.
enum TestPicture {
    case room, selfie
    /// My profile picture (`ProfileCamera.standIn`).
    case person

    /// In degrees. Darkening (the film behind white text) and JPEG keep the hue.
    var hue: Double {
        switch self {
        case .room: return 185
        case .selfie: return 316
        case .person: return 94
        }
    }

    var name: String {
        switch self {
        case .room: return "the class photo"
        case .selfie: return "the selfie"
        case .person: return "my picture"
        }
    }
}

/// The app on one simulated phone.
@MainActor
final class TendanceApp {
    let app = XCUIApplication()
    private let test: XCTestCase
    /// Prefix of every screenshot name, e.g. "3-A".
    private let step: String
    private var shots = 0
    /// Since the app was opened, a field had to be tapped again for the keyboard (`focus`).
    private var hasLostFocus = false
    /// Just before the last `tap`.
    private var tappedAt = Date()
    /// How long a field may take to get the keyboard focus.
    private let focusWait: TimeInterval = 12
    /// As lib.sh has iOS's log write it.
    private let logTime: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return format
    }()
    /// What floats over the lower end of the content: the Snap button and the tab bar.
    private let bars: [XCUIElement]

    /// - Parameter isOldApp: the app from before the new screens (`UpdateTests`), without identifiers.
    init(_ test: XCTestCase, step: String, isOldApp: Bool = false) {
        self.test = test
        self.step = step
        let app = self.app
        bars = isOldApp ? [app.buttons["Timetable"].firstMatch]
            : ["home.snap", "tab.home"].map { app.descendants(matching: .any).matching(identifier: $0).firstMatch }
    }

    // MARK: Launch

    /// `settings`: values for the app's own switches, for this launch only (`-key value`).
    /// `also`: more arguments of `UITestHooks`.
    /// `madeUpCrews`: a stand-in behind the joining screens, for a build without Firebase.
    func launch(testMode: Bool = true, classInProgress: Bool = false, madeUpCrews: Bool = false, also: [String] = [],
                settings: [String: String] = [:]) {
        app.launchArguments = (testMode ? ["-uitest"] : []) + (classInProgress ? ["-uitest-class-in-progress"] : [])
            + (madeUpCrews ? ["-uitest-crews"] : []) + also
            + settings.sorted { $0.key < $1.key }.flatMap { ["-\($0.key)", $0.value] }
        if let zone = E2E.timeZone { app.launchEnvironment["TZ"] = zone }
        app.launch()
        hasLostFocus = false
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "The app did not start")
    }

    /// The app saves on the phone first and sends in the background: leave it open a moment before
    /// the phase ends (which closes it).
    func letWritesReachTheServer() {
        Thread.sleep(forTimeInterval: 8)
    }

    // MARK: Finding things

    private var everything: XCUIElementQuery { app.descendants(matching: .any) }

    func element(_ id: String) -> XCUIElement { everything.matching(identifier: id).firstMatch }

    /// The first element that reads out all of these words. Never the Snap button: while a class is on it floats
    /// over every tab with the class's name on it, and would be found instead of the class.
    func reading(_ words: String..., as type: XCUIElement.ElementType = .any) -> XCUIElement {
        let each = words.map { NSPredicate(format: "label CONTAINS %@", $0) } + [NSPredicate(format: "NOT label BEGINSWITH 'Snap '")]
        return app.descendants(matching: type).matching(NSCompoundPredicate(andPredicateWithSubpredicates: each)).firstMatch
    }

    func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }

    /// The button with these words that a finger can reach: a sheet can cover another one with the same words.
    func frontButton(_ words: String) -> XCUIElement {
        let all = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words))
        return all.allElementsBoundByIndex.first { $0.isHittable } ?? all.firstMatch
    }

    // MARK: Seeing

    /// Where the part of the screen starts that something covers: the keyboard with its row of suggestions,
    /// the Snap button and the tab bar, when they are up (not under Stories, the camera or a sheet).
    private var coveredFrom: CGFloat {
        var edge = app.frame.maxY
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, keyboard.frame.height > 0 { edge = min(edge, keyboard.frame.minY - Self.suggestions) }
        for bar in bars where bar.exists && bar.isHittable { edge = min(edge, bar.frame.minY) }
        return edge
    }

    /// The row of suggestions isn't part of the keyboard's frame.
    private static let suggestions: CGFloat = 45

    /// All of it is on the screen, and nothing that floats over the content covers it.
    private func isInView(_ element: XCUIElement, coveredFrom limit: CGFloat) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame, screen = app.frame
        return frame.width > 0 && frame.height > 0 && frame.minX >= screen.minX - 2 && frame.maxX <= screen.maxX + 2
            && frame.minY >= screen.minY - 2 && frame.maxY <= limit + 2
    }

    /// Waits until it's there, scrolls to it if needed, and fails when a person still couldn't see it.
    /// - Parameter above: false for the bars themselves, which nothing covers.
    @discardableResult
    func see(_ element: XCUIElement, timeout: TimeInterval = 30, above bars: Bool = true, _ what: String,
             file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // Lists make their rows when they come near the screen: a short wait, then look for it by scrolling.
        let isThere = element.waitForExistence(timeout: timeout)
        let limit = bars ? coveredFrom : app.frame.maxY
        for _ in 0..<8 {
            if isInView(element, coveredFrom: limit) { return element }
            scroll(down: !element.exists || element.frame.minY >= app.frame.minY)
        }
        if isInView(element, coveredFrom: limit) { return element }
        screenshot("FAILED-\(what)")
        let why = element.exists ? "it is at \(element.frame), and only what's above \(Int(limit)) pt can be seen"
            : (isThere ? "it went away" : "it isn't there (after \(Int(timeout)) s)")
        XCTFail("Can't see \(what): \(why)", file: file, line: line)
        return element
    }

    /// Sees it, and taps it like a finger would. `hold`: how long the finger stays; nil for iOS's own quick tap.
    func tap(_ element: XCUIElement, timeout: TimeInterval = 30, above bars: Bool = true, hold: TimeInterval? = nil, _ what: String,
             file: StaticString = #filePath, line: UInt = #line) {
        see(element, timeout: timeout, above: bars, what, file: file, line: line)
        guard element.exists else { return }
        // A moment after it's drawn, a slow machine may still be opening the screen.
        for _ in 0..<10 where !element.isHittable { Thread.sleep(forTimeInterval: 1) }
        // Scrolled a little too far: it's behind the title bar. Back down a bit.
        let title = app.navigationBars.firstMatch
        if !element.isHittable, title.exists, element.frame.minY < title.frame.maxY {
            scroll(down: false)
            see(element, timeout: timeout, above: bars, what, file: file, line: line)
        }
        if !element.isHittable {
            screenshot("FAILED-tap-\(what)")
            XCTFail("\(what) can't be tapped: something is over it", file: file, line: line)
        }
        tappedAt = Date()
        if let hold { element.press(forDuration: hold) } else { element.tap() }
    }

    /// Taps a button that goes away when it works. On a busy machine the tap can get lost: if the button is
    /// still there after 15 s, it's tapped once more (and the run shows a warning).
    func tapAway(_ button: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(button, what, file: file, line: line)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: button)
        guard XCTWaiter().wait(for: [gone], timeout: 15) != .completed, button.exists, button.isHittable else { return }
        print("LOST TAP: \(step), \(what) was still waiting; tapping it again")   // lib.sh warns
        button.tap()
    }

    /// Only looks: on the screen as it is now, without scrolling.
    func isShowing(_ element: XCUIElement, within timeout: TimeInterval = 0) -> Bool {
        (timeout == 0 ? element.exists : element.waitForExistence(timeout: timeout)) && isInView(element, coveredFrom: coveredFrom)
    }

    /// Waits until it's the picked one. `tap()` can return before the app has heard the finger go up, so its state
    /// right after a tap can still be the old one. Never taps again: a tap that does nothing has to fail.
    func seePicked(_ element: XCUIElement, timeout: TimeInterval = 10, _ message: String,
                   file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists, element.isSelected { return }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        screenshot("FAILED-\(message)")
        XCTFail("\(message) (after \(Int(timeout)) s)", file: file, line: line)
    }

    func seeGone(_ element: XCUIElement, timeout: TimeInterval = 30, _ what: String,
                 file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        if XCTWaiter().wait(for: [gone], timeout: timeout) != .completed {
            screenshot("FAILED-\(what)")
            XCTFail("Still on screen after \(Int(timeout)) s: \(what)", file: file, line: line)
        }
    }

    /// About a third of a screen, without momentum, on the part nothing covers (a drag that starts on the
    /// keyboard scrolls nothing). Along the left edge, so it never draws in the signing box of the bet.
    func scroll(down: Bool, by share: CGFloat = 0.32) {
        let low = min(coveredFrom - 16, app.frame.height * 0.66), high = max(130, low - app.frame.height * share)
        let corner = app.coordinate(withNormalizedOffset: .zero)
        let from = corner.withOffset(CGVector(dx: 14, dy: down ? low : high)), to = corner.withOffset(CGVector(dx: 14, dy: down ? high : low))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.1)
        Thread.sleep(forTimeInterval: 0.6)   // a tap while the list still settles only stops it
    }

    func scrollToEnd() { for _ in 0..<5 { app.swipeUp(velocity: .fast) } }
    /// Not on a sheet that a swipe down closes: once the list is at its top, the next swipe closes it (`scrollUp`).
    func scrollToTop() { for _ in 0..<5 { app.swipeDown(velocity: .fast) } }

    /// Back up to something higher in the list, on a sheet too: short, slow drags, which can't close it, and none
    /// once a finger can reach it. A row that isn't there may only be too far up to have been made.
    func scrollUp(to element: XCUIElement) {
        for _ in 0..<25 {
            if element.exists, element.frame.minY > app.frame.midY || (element.isHittable && isShowing(element)) { return }
            scroll(down: false, by: 0.15)
        }
    }

    /// The title bar's back button. Without one it fails here and the test goes on; a tap on nothing would end it.
    func back(from what: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.navigationBars.buttons.firstMatch
        // The page before may still be sliding in or out.
        for _ in 0..<10 where !(button.exists && button.isHittable) { Thread.sleep(forTimeInterval: 1) }
        guard button.exists, button.isHittable else {
            screenshot("FAILED-back-from-\(what)")
            return XCTFail("No way back from \(what)", file: file, line: line)
        }
        button.tap()
    }

    /// While I type in `field`, a page's own button sits right on top of the keyboard: all of both can be seen, and a
    /// finger reaches them. Not for `see`: that leaves room for the row of suggestions, which these fields don't
    /// have, and it scrolls, while this button never moves with the page.
    func seeOnKeyboard(_ button: XCUIElement, under field: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 30), "No keyboard under \(what)", file: file, line: line)
        func isRight() -> Bool {
            guard button.exists, field.exists, keyboard.exists, keyboard.frame.height > 0 else { return false }
            return isInView(button, coveredFrom: keyboard.frame.minY) && isInView(field, coveredFrom: button.frame.minY)
                && button.isHittable && field.isHittable
        }
        // The keyboard and the page may still be moving.
        for _ in 0..<15 where !isRight() { Thread.sleep(forTimeInterval: 1) }
        guard !isRight() else { return }
        screenshot("FAILED-\(what)")
        func place(_ element: XCUIElement) -> String { element.exists ? "\(element.frame), \(element.isHittable ? "" : "not ")reachable" : "not there" }
        XCTFail("Can't see \(what) and its field above the keyboard. Button: \(place(button)). Field: \(place(field)). Keyboard: \(place(keyboard))",
                file: file, line: line)
    }

    /// Taps the field and types (`focus`).
    func type(_ text: String, into field: XCUIElement, hold: TimeInterval? = nil, _ what: String,
              file: StaticString = #filePath, line: UInt = #line) {
        guard focus(field, hold: hold, what, file: file, line: line) else { return }
        field.typeText(text)
    }

    /// Taps the field until what is typed goes to it. On a busy machine iOS can lose its keyboard and take the focus
    /// back: then the field is tapped once more, as a person would, so the rest can still be tested. That is only
    /// excused when iOS's log says it did that, between the tap and the message here: lib.sh fails the test for a tap
    /// that never gave the field the focus. The second tap is always a quick one.
    /// One that still has no focus fails here, and so does the second time since the app was opened.
    @discardableResult
    func focus(_ field: XCUIElement, hold: TimeInterval? = nil, _ what: String,
               file: StaticString = #filePath, line: UInt = #line) -> Bool {
        tap(field, hold: hold, what, file: file, line: line)
        // A new iPhone explains its keyboard first.
        let tip = app.buttons["Continue"].firstMatch
        if app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Speed up your typing'")).firstMatch.exists, tip.exists { tip.tap() }
        if hasFocus(field, within: focusWait) { return true }
        let isFirstTime = !hasLostFocus
        hasLostFocus = true
        if isFirstTime {
            screenshot("focus-lost-\(what)")
            let times = "\(logTime.string(from: tappedAt)) to \(logTime.string(from: Date()))"
            print("LOST FOCUS: \(times), \(step), \(what) had no keyboard focus; tapping it again")   // lib.sh looks up why
            tap(field, what, file: file, line: line)
            if hasFocus(field, within: focusWait) { return true }
        }
        screenshot("FAILED-focus-\(what)")
        XCTFail(isFirstTime ? "\(what) doesn't take the keyboard focus, not even after a second tap"
            : "\(what) has no keyboard focus: the second time since the app was opened", file: file, line: line)
        return false
    }

    /// The tap that gave the empty name field no focus, the first since its page opened, lasted this long (run
    /// 52302234608). The field is in a scroll view, which may keep a touch to itself for the first 0.15 s.
    static let slowTap: TimeInterval = 0.18

    /// The field takes the focus however long the finger stays, up to a long press: people hold for 0.05 to 0.3 s.
    /// Never taps again.
    func seeTakesSlowTaps(_ field: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        for hold in [0.05, 0.12, 0.18, 0.25, 0.35] {
            see(field, what, file: file, line: line)
            field.press(forDuration: hold)
            guard hasFocus(field, within: focusWait) else {
                screenshot("FAILED-focus-after-\(hold)-s")
                XCTFail("\(what) didn't take the keyboard focus from a finger that stayed \(hold) s", file: file, line: line)
                continue
            }
            field.typeText("\n")   // the keyboard goes down again
            seeGone(app.keyboards.firstMatch, "the keyboard, after Done in \(what)", file: file, line: line)
        }
    }

    /// The words above the field and the line under it take the tap too.
    func seeTakesTapsAround(_ field: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        for (edge, away) in [(0.0, -14.0), (1.0, 5.0)] {
            see(field, what, file: file, line: line)
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: edge)).withOffset(CGVector(dx: 0, dy: away)).tap()
            guard hasFocus(field, within: 10) else {
                screenshot("FAILED-focus-around")
                XCTFail("\(what) didn't take the keyboard focus from a tap \(away < 0 ? "above" : "under") it", file: file, line: line)
                continue
            }
            field.typeText("\n")   // the keyboard goes down again
            seeGone(app.keyboards.firstMatch, "the keyboard, after Done in \(what)", file: file, line: line)
        }
    }

    /// What is typed goes to this field, or to something in it.
    private func hasFocus(_ field: XCUIElement, within timeout: TimeInterval) -> Bool {
        let focused = everything.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            // Each in one go: asking for the frame of something that has just gone fails the test.
            if let a = try? focused.snapshot().frame, let b = try? field.snapshot().frame, a.intersects(b) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return false
    }

    // MARK: Seeing a picture

    /// The part of the screen (or of `frame`) that has this picture's colour, 0…1.
    func share(of picture: TestPicture, in frame: CGRect? = nil) -> Double {
        ScreenPixels(XCUIScreen.main.screenshot().image, frame: frame, screen: app.frame)?.share { hue, saturation, brightness in
            let away = abs(hue - picture.hue)
            return min(away, 360 - away) < 14 && saturation > 0.45 && brightness > 0.12
        } ?? 0
    }

    /// The picture itself is drawn, not a grey box or a spinner: at least `least` of the screen (or of
    /// `element`) has its colour.
    func see(_ picture: TestPicture, atLeast least: Double, in element: XCUIElement? = nil, timeout: TimeInterval = 40,
             file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        var share = 0.0
        repeat {
            share = self.share(of: picture, in: element?.frame)
            if share >= least { return }
            Thread.sleep(forTimeInterval: 1)
        } while Date() < deadline
        screenshot("FAILED-\(picture.name)")
        XCTFail(String(format: "Can't see %@: its colour fills %.1f%% of the place, not %.1f%%", picture.name, share * 100, least * 100),
                file: file, line: line)
    }

    // MARK: Screenshots

    /// GitHub refuses all the pictures of a run when one name has a colon, a question mark or a quote in it. So only
    /// plain letters, digits, "-", "_" and "." stay. The number in front keeps every name its own.
    private static func fileName(_ name: String) -> String {
        String(name.prefix(150).map { (c: Character) -> Character in
            let isPlain = c.isASCII && (c.isLetter || c.isNumber)
            return isPlain || "-_.".contains(c) ? c : "-"
        })
    }

    /// Kept in the result bundle (always) and, in CI, written as a PNG next to the others.
    func screenshot(_ name: String) {
        shots += 1
        let fileName = Self.fileName(String(format: "%@-%02d-%@", step, shots, name))
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = fileName
        attachment.lifetime = .keepAlways
        test.add(attachment)
        if let dir = E2E.screenshotDir {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(fileName + ".png")
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: url)
            // The script sees this picture and writes down what the app is doing (scripts/e2e/lib.sh): keep it open.
            if name.hasPrefix("FAILED") { Thread.sleep(forTimeInterval: 10) }
        }
    }

    // MARK: Setup and interruptions

    /// Answers one of iOS's own questions with yes, however long it takes to come (60 s at most). False, and a failure
    /// here, when it never comes or stays.
    ///
    /// Until then nothing may touch the app: XCTest answers a question that's in the way of a touch by itself, with
    /// "Don't Allow". One that comes after the 60 s is allowed too, so it can't answer that either.
    func allow(_ answer: String, picture: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let button = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons[answer].firstMatch
        guard button.waitForExistence(timeout: 60) else {
            screenshot("FAILED-\(what)")
            XCTFail("iOS didn't ask within 60 s: \(what)", file: file, line: line)
            test.addUIInterruptionMonitor(withDescription: what) { alert in
                let late = alert.buttons[answer].firstMatch
                guard late.exists else { return false }
                print("LATE QUESTION: \(what) came after the 60 s")   // lib.sh warns
                late.tap()
                return true
            }
            return false
        }
        screenshot(picture)
        button.tap()
        seeGone(button, what, file: file, line: line)
        return !button.exists
    }

    /// The welcome of a build without Firebase, which only offers a look around.
    func skipSetup() {
        see(element("setup.continue"), "the welcome's Look around button")
        screenshot("setup")
        tapAway(element("setup.continue"), "the welcome's Look around button")
        see(element("tab.home"), above: false, "the tab bar after the welcome")
    }

    /// A new badge can open by itself, 1.5 s after the app does. Keeps a picture of it and closes it.
    /// `wait`: longer on a fresh install, where last week's fake badge is new.
    func closeNewBadgeIfShown(wait: TimeInterval = 3) {
        let close = button("Not now")
        guard close.waitForExistence(timeout: wait) else { return }
        Thread.sleep(forTimeInterval: 1)   // it springs in
        screenshot("new-badge")
        for _ in 0..<4 where close.exists {
            close.tap()
            Thread.sleep(forTimeInterval: 1)
        }
    }

    // MARK: Tabs, Crews

    func openTab(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(element("tab.\(label.lowercased())"), above: false, "the \(label) tab", file: file, line: line)
    }

    /// Opens the photos from Home, the way it has at that moment: the photo in the frame, or the button in its corner.
    func openPhotos(file: StaticString = #filePath, line: UInt = #line) {
        let ways = everything.matching(NSPredicate(format: "identifier IN {'home.photo', 'home.photos', 'home.mine'}"))
        openPhotos(with: ways.firstMatch, "the way to the photos on Home", file: file, line: line)
    }

    func openPhotos(with way: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(way, what, file: file, line: line)
        // The bar goes once they fill the screen.
        seeGone(element("tab.home"), "the tab bar, over the photos", file: file, line: line)
        see(element("stories.close"), above: false, "the photos' ✕", file: file, line: line)
    }

    /// With the ✕, back to this tab.
    func closePhotos(to tab: String = "home", file: StaticString = #filePath, line: UInt = #line) {
        tap(element("stories.close"), above: false, "the photos' ✕", file: file, line: line)
        seeGone(element("stories.close"), "the photos, closed", file: file, line: line)
        seePicked(element("tab.\(tab)"), "Closed, the photos should leave me on \(tab)", file: file, line: line)
    }

    /// One finger over the screen, between two points of it (0…1).
    func drag(from: CGVector, to: CGVector, velocity: XCUIGestureVelocity = .default) {
        app.coordinate(withNormalizedOffset: from)
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: to), withVelocity: velocity, thenHoldForDuration: 0.1)
        Thread.sleep(forTimeInterval: 1)
    }

    /// Swipes once to the page to the right (or to the left), and waits until it's there (`waitForPage`). False, and
    /// one failure, when it ended somewhere else: the swipes after it start from there, so they'd say nothing.
    @discardableResult
    func swipe(next: Bool, at y: CGFloat = 0.66, to tab: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        drag(from: CGVector(dx: next ? 0.9 : 0.1, dy: y), to: CGVector(dx: next ? 0.1 : 0.9, dy: y))
        let close = element("stories.close")
        return waitForPage("The swipe should end on \(tab)", file: file, line: line) {
            let icon = self.element("tab.\(tab)")
            return icon.exists && icon.isSelected && !close.exists
        }
    }

    /// Waits after a swipe, as long as the page still moves or the app doesn't answer (a busy Mac), but 60 s at most.
    /// When the app answers and the page stays in the same place for 5 s, it's stuck: that fails, and says where.
    /// Never swipes again.
    @discardableResult
    func waitForPage(_ message: String, file: StaticString = #filePath, line: UInt = #line, _ isThere: () -> Bool) -> Bool {
        let start = Date()
        var place = "", since = start
        while true {
            let asked = Date()
            if isThere() {
                let waited = Int(Date().timeIntervalSince(start))
                if waited > 10 { print("SLOW SWIPE: \(step), \(message): it took \(waited) s") }   // lib.sh warns
                return true
            }
            let answered = Date(), now = pagePlace(), end = Date()
            // An app that's busy for 3 s is stuck to its own watchdog too (`UITestHooks`). Then the 5 s start again.
            let isBlocked = answered.timeIntervalSince(asked) > 3 || end.timeIntervalSince(answered) > 3
            if now != place || isBlocked { (place, since) = (now, end) }
            let still = end.timeIntervalSince(since), waited = end.timeIntervalSince(start)
            if still >= 5 || waited >= 60 {
                screenshot("FAILED-\(message)")
                let why = still >= 5 ? "stuck at \(place): the app answers, and it hasn't moved for \(Int(still)) s"
                    : "not there after \(Int(waited)) s, and still moving or not answering, last at \(place)"
                XCTFail("\(message): \(why)", file: file, line: line)
                return false
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    /// Where the page is, from something on it that moves with it: "stories.close x 344.0".
    private func pagePlace() -> String {
        let close = element("stories.close")
        let mark = close.exists ? close
            : everything.matching(NSPredicate(format: "identifier IN {'me.settings', 'home.title', 'board.line'}")).firstMatch
        // In one go: asking for the frame of something that has just gone fails the test.
        guard mark.exists, let seen = try? mark.snapshot() else { return "an unknown place" }
        return String(format: "%@ x %.1f", seen.identifier, Double(seen.frame.minX))
    }

    /// Which photo is on in Stories: "Friend 2 of 5, photo 1 of 3".
    var storyPlace: String {
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Friend ' AND label CONTAINS ', photo '")).firstMatch
        return line.waitForExistence(timeout: 10) ? line.label : ""
    }

    /// The name of the Crew that's shown, as a button: on the Crew page, and on Home for somebody with several Crews.
    /// The other tab's button can still be in the tree.
    var crewName: XCUIElement {
        let names = everything.matching(identifier: "crews.switcher")
        return names.allElementsBoundByIndex.first { $0.isHittable } ?? names.firstMatch
    }

    /// Picks a Crew from the list behind the name (Home and the Crew page).
    func pickCrew(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        openCrewList(file: file, line: line)
        let row = element("crews.pick.\(name)")
        tap(row, above: false, "\(name) in the list of Crews", file: file, line: line)
        seeGone(row, "the list of Crews", file: file, line: line)
        seeCrew(name, file: file, line: line)
    }

    func openCrewList(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(everything.matching(identifier: "crews.switcher").firstMatch.waitForExistence(timeout: 30),
                      "The Crew's name isn't at the top", file: file, line: line)
        if !crewName.isHittable { scrollToTop() }
        tap(crewName, "the Crew's name", file: file, line: line)
        see(reading("Your Crews"), above: false, "the list of Crews", file: file, line: line)
    }

    /// This Crew is the one shown now.
    func seeCrew(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        // Right after a launch Home may not be drawn yet, and asking for the label of nothing ends the test.
        guard element("crews.switcher").waitForExistence(timeout: 30) else {
            return XCTFail("The Crew's name isn't at the top", file: file, line: line)
        }
        let deadline = Date().addingTimeInterval(10)
        while !crewName.label.hasPrefix(name), Date() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertTrue(crewName.label.hasPrefix(name), "\(name) should now be the Crew shown, not “\(crewName.label)”", file: file, line: line)
    }

    /// Someone's row on the Crew page. Its words are read as one: "Number 1, Ana, 100%" ("You" for me), or
    /// "No place yet, Ana".
    func boardRow(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "(label BEGINSWITH 'Number' OR label BEGINSWITH 'No place yet') AND label CONTAINS %@", ", \(name)")).firstMatch
    }

    /// Their row on the Crew page, once it says they went to their one class (and so have a place).
    @discardableResult
    func seeCounted(_ name: String) -> XCUIElement {
        let row = boardRow(name)
        see(row, "\(name)'s row on the Crew page")
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Number' AND label ENDSWITH ', 100%'"), object: row)
        XCTAssertEqual(XCTWaiter().wait(for: [counted], timeout: 60), .completed, "The Crew page doesn't say \(name) went (\(row.label))")
        return row
    }

    // MARK: Me → Settings → More → Your Crews

    func openYourCrews() {
        openTab("Me")
        tap(element("me.settings"), "the Settings button on Me")
        tap(element("settings.more"), "More, in Settings")
        tap(element("settings.crews"), "Join or start a Crew")
        XCTAssertTrue(app.navigationBars["Your Crews"].waitForExistence(timeout: 15), "The Your Crews screen didn't open")
    }

    // MARK: Joining

    /// From "Name your crew" to Home, or back to where it was opened.
    func startCrew(_ name: String) {
        type(name + "\n", into: element("crews.newCrewName"), "the Crew name field")
        screenshot("name-\(name)")
        let next = element("crews.create")
        tap(next, "Next, after the Crew's name")
        arrive(at: element("classes.title"), after: next, "When are your classes?, for \(name)")
        screenshot("classes-\(name)")
        leaveTimetableForLater()
    }

    /// Types it, on "Type your code", and looks for the Crew.
    func typeCode(_ code: String) {
        type(code, into: element("crews.joinCode"), "the invite code field")
        tap(element("crews.join"), "Find my seat")
    }

    /// Past "When are your classes?".
    func leaveTimetableForLater() {
        tapAway(element("classes.later"), "Do this later")
    }

    /// After a button that asks the server: the next screen, or the error that says what went wrong.
    ///
    /// On a busy machine the tap itself can get lost, or the answer can take longer than the app waits. Then
    /// the button is tapped again, as a person would. That can't make a second Crew: the app sends the same
    /// one again (`CircleService.create`), and run-scenario.sh counts them.
    func arrive(at place: XCUIElement, after button: XCUIElement, _ what: String, timeout: TimeInterval = 150,
                file: StaticString = #filePath, line: UInt = #line) {
        let error = element("crews.error")
        let deadline = Date().addingTimeInterval(timeout)
        var tapAgain = Date().addingTimeInterval(20), triesLeft = 2
        while Date() < deadline {
            if place.exists { return }
            let noAnswer = error.exists && error.label.contains("no answer yet")
            if error.exists, !noAnswer || triesLeft == 0 {
                screenshot("FAILED-error-\(what)")
                XCTFail("On the way to \(what): \(error.label)", file: file, line: line)
                return
            }
            if noAnswer || Date() > tapAgain, triesLeft > 0, button.exists, button.isEnabled, button.isHittable {
                triesLeft -= 1
                tapAgain = Date().addingTimeInterval(40)
                print("LOST TAP: \(step), no answer yet on the way to \(what); tapping again")   // lib.sh warns
                button.tap()
            }
            Thread.sleep(forTimeInterval: 1)
        }
        screenshot("FAILED-\(what)")
        XCTFail("\(what) never came", file: file, line: line)
    }

    /// The Crew at the top of Your Crews, with its code.
    func seeCrewShown(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        scrollToTop()
        let shown = everything.matching(NSPredicate(
            format: "(identifier == 'crews.shown' AND (label CONTAINS %@ OR value == %@)) OR (elementType == \(XCUIElement.ElementType.staticText.rawValue) AND label == %@)",
            name, name, name)).firstMatch
        see(shown, "\(name) on Your Crews", file: file, line: line)
        see(element("crews.inviteCode"), "\(name)'s invite code", file: file, line: line)
    }

    // MARK: The camera

    /// Opens the camera on Home and takes the picture; ends on the post step.
    func takePhoto() {
        tap(element("home.camera"), "the camera on Home")
        let shutter = see(element("camera.shutter"), "the camera's shutter")
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: shutter)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 15), .completed, "The shutter never became enabled")
        see(.room, atLeast: 0.3)
        see(.selfie, atLeast: 0.01)
        screenshot("camera")
        shutter.tap()
        see(element("camera.post"), "the Post photo button")
        see(.room, atLeast: 0.2)
        see(.selfie, atLeast: 0.01)
    }

    func crewChoice(_ name: String) -> XCUIElement { element("camera.crew.\(name)") }

    // MARK: The bet

    /// From the Crew page to the bet on its paper.
    func openBet(_ strip: String) {
        tap(reading(strip, as: .button), "the bet's note on the Crew page")
    }

    /// Draws a zigzag with a finger, signs with it and says yes to "Sign it for good?".
    func sign(as name: String) {
        let box = see(reading("Sign here with your finger"), "the box to sign in")
        let points: [(CGFloat, CGFloat)] = [(0.10, 0.20), (0.28, 0.80), (0.42, 0.25), (0.58, 0.80), (0.80, 0.20)]
        // Coordinates follow the element, whose name changes with the first stroke: fixed points instead.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let frame = box.frame
        let spots = points.map { origin.withOffset(CGVector(dx: frame.minX + $0.0 * frame.width, dy: frame.minY + $0.1 * frame.height)) }
        for (from, to) in zip(spots, spots.dropFirst()) {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.05)
        }
        let drawn = see(reading("Your signature"), timeout: 5, "my signature in the box")
        XCTAssertEqual(drawn.value as? String, "Drawn", "The finger left no signature")
        screenshot("signature-drawn")

        let sign = button("Sign it")
        tap(sign, "the Sign it button")
        XCTAssertTrue(reading("Sign it for good?").waitForExistence(timeout: 10), "No question before signing for good")
        Thread.sleep(forTimeInterval: 1)   // it slides in
        screenshot("sign-for-good")
        // The question's own button has the same words: the lowest one that a finger can reach.
        let yes = app.buttons.matching(NSPredicate(format: "label == 'Sign it'")).allElementsBoundByIndex.last { $0.isHittable }
        (yes ?? sign).tap()
    }
}

/// The colours on a screenshot, made small.
private struct ScreenPixels {
    private var bytes: [UInt8]

    /// `frame`: only this part, in the screen's points.
    init?(_ image: UIImage, frame: CGRect?, screen: CGRect) {
        guard var picture = image.cgImage, screen.width > 0 else { return nil }
        if let frame {
            let scale = CGFloat(picture.width) / screen.width
            let part = frame.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
            guard let cut = picture.cropping(to: part) else { return nil }
            picture = cut
        }
        let width = 120, height = max(1, 120 * picture.height / max(1, picture.width))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.bytes = bytes
    }

    /// The part of the pixels that match: hue in degrees, saturation and brightness 0…1.
    func share(_ matches: (Double, Double, Double) -> Bool) -> Double {
        var count = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let r = Double(bytes[i]) / 255, g = Double(bytes[i + 1]) / 255, b = Double(bytes[i + 2]) / 255
            let high = max(r, g, b), spread = high - min(r, g, b)
            var hue = 0.0
            if spread > 0 {
                if high == r { hue = (g - b) / spread } else if high == g { hue = 2 + (b - r) / spread } else { hue = 4 + (r - g) / spread }
                hue = (hue * 60).truncatingRemainder(dividingBy: 360)
                if hue < 0 { hue += 360 }
            }
            if matches(hue, high > 0 ? spread / high : 0, high) { count += 1 }
        }
        return Double(count) / Double(max(1, bytes.count / 4))
    }

    /// The part of the screen that is darker than this.
    static func dark(below brightness: Double, _ image: UIImage, screen: CGRect) -> Double {
        ScreenPixels(image, frame: nil, screen: screen)?.share { $2 < brightness } ?? 1
    }
}

extension TendanceApp {
    /// Nearly all of the screen is black (or the app's own near-black).
    var isScreenBlack: Bool { ScreenPixels.dark(below: 0.12, XCUIScreen.main.screenshot().image, screen: app.frame) > 0.9 }
    /// On a screen without a photo: the dark look, not the light one.
    var isScreenDark: Bool { ScreenPixels.dark(below: 0.3, XCUIScreen.main.screenshot().image, screen: app.frame) > 0.5 }
}
