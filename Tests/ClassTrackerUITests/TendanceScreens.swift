import XCTest

/// Page-object helpers for the end-to-end scenario. Every screen the tests touch is reached
/// through here, by accessibility identifier where the app has one, so when the screens are
/// rebuilt (stages 4 and 5) only this file needs updating.
enum E2E {
    static let crewA = "Lab Rats"
    static let crewB = "Roomies"
    static let studentA = "Ana"
    static let studentB = "Ben"
    static let className = "E2E Lab"   // Debug/UITestHooks.swift
    static let caption = "Lab day with the whole crew"
    static let comment = "Great shot, see you next class"
    static let reaction = "🔥"

    private static var env: [String: String] { ProcessInfo.processInfo.environment }
    /// Lab Rats' invite code, read by the CI script from the Firestore emulator
    /// (TEST_RUNNER_E2E_INVITE_CODE).
    static var inviteCode: String? { env["E2E_INVITE_CODE"].flatMap { $0.isEmpty ? nil : $0 } }
    /// Where PNG copies of the screenshots go (TEST_RUNNER_E2E_SCREENSHOT_DIR); they are also
    /// attached to the result bundle.
    static var screenshotDir: String? { env["E2E_SCREENSHOT_DIR"].flatMap { $0.isEmpty ? nil : $0 } }
}

/// The app on one simulated phone.
@MainActor
final class TendanceApp {
    let app = XCUIApplication()
    private let test: XCTestCase
    /// Prefix of every screenshot name, e.g. "3-A".
    private let step: String
    private var shots = 0

    init(_ test: XCTestCase, step: String) {
        self.test = test
        self.step = step
    }

    // MARK: Launch

    func launch(classInProgress: Bool = false) {
        app.launchArguments = ["-uitest"] + (classInProgress ? ["-uitest-class-in-progress"] : [])
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "The app did not start")
    }

    func relaunch() {
        app.terminate()
        launch()
    }

    /// The app saves on the phone first and sends in the background: leave it open a moment before
    /// the phase ends (which closes it).
    func letWritesReachTheServer() {
        Thread.sleep(forTimeInterval: 8)
    }

    // MARK: Finding things

    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// The first element with this identifier whose label contains `text`.
    func element(_ id: String, containing text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", id, text))
            .firstMatch
    }

    @discardableResult
    func expect(_ element: XCUIElement, timeout: TimeInterval = 30, _ what: String,
                file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            screenshot("FAILED-\(what)")
            XCTFail("Not on screen after \(Int(timeout)) s: \(what)", file: file, line: line)
        }
        return element
    }

    func expectGone(_ element: XCUIElement, timeout: TimeInterval = 30, _ what: String,
                    file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        if XCTWaiter().wait(for: [gone], timeout: timeout) != .completed {
            screenshot("FAILED-\(what)")
            XCTFail("Still on screen after \(Int(timeout)) s: \(what)", file: file, line: line)
        }
    }

    /// Scrolls (up first, then back down) until the element is hittable. Lists are lazy, so an
    /// element below the fold may not exist until scrolled to.
    @discardableResult
    func reveal(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        for i in 0..<12 {
            if element.exists && element.isHittable { return element }
            if i < 7 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
        }
        if !(element.exists && element.isHittable) {
            screenshot("FAILED-\(what)")
            XCTFail("Couldn't scroll to: \(what)", file: file, line: line)
        }
        return element
    }

    /// Scrolls down until the element is above the floating tab bar, so the next screenshot shows
    /// it. By position: `isHittable` is also true for what the bar covers. Never fails: the
    /// assertions are separate.
    func scrollIntoView(_ element: XCUIElement) {
        let barTop = self.element("tab.home").frame.minY
        for _ in 0..<4 {
            if element.exists && element.frame.maxY < barTop { return }
            app.swipeUp(velocity: .slow)
        }
    }

    func type(_ text: String, into field: XCUIElement, _ what: String) {
        reveal(field, what).tap()
        field.typeText(text)
    }

    // MARK: Screenshots

    /// Kept in the result bundle (always) and, in CI, written as a PNG next to the others.
    func screenshot(_ name: String) {
        shots += 1
        let fileName = String(format: "%@-%02d-%@", step, shots, name)
            .replacingOccurrences(of: " ", with: "-")
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = fileName
        attachment.lifetime = .keepAlways
        test.add(attachment)
        if let dir = E2E.screenshotDir {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(fileName + ".png")
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: url)
        }
    }

    // MARK: Setup and interruptions

    /// Setup (notifications only): skip it.
    func skipSetup() {
        let button = expect(element("setup.continue"), "Setup's Skip for now button")
        screenshot("setup")
        button.tap()
        expect(element("tab.home"), "the tab bar after setup")
    }

    /// Last week's recap can take over the screen on the first open (fake data on a fresh install).
    func dismissRecapIfShown(wait: TimeInterval = 2) {
        let close = element("recap.close")
        if close.waitForExistence(timeout: wait) { close.tap() }
    }

    // MARK: Tabs

    func openTab(_ label: String) {
        dismissRecapIfShown(wait: 0)
        let tab = expect(element("tab.\(label.lowercased())"), "the \(label) tab")
        tab.tap()
    }

    // MARK: Settings → Your Crews

    func openYourCrews() {
        openTab("Settings")
        expect(element("settings.crews"), "Settings → Your Crews").tap()
        expect(app.navigationBars["Your Crews"], "the Your Crews screen")
    }

    func saveName(_ name: String) {
        type(name, into: element("crews.name"), "the name field")
        reveal(element("crews.saveName"), "Save name").tap()
        expect(element("crews.newCrewName"), "the Create Crew section after saving the name")
    }

    func createCrew(_ name: String) {
        type(name, into: element("crews.newCrewName"), "the Crew name field")
        reveal(element("crews.create"), "Create Crew").tap()
        waitForCrewShown(name)
    }

    func joinCrew(code: String, expecting name: String) {
        type(code, into: element("crews.joinCode"), "the invite code field")
        reveal(element("crews.join"), "Join Crew").tap()
        waitForCrewShown(name)
    }

    /// After Create or Join: the Crew's name appears at the top of Your Crews (the Crew section),
    /// or the screen's error line explains what went wrong.
    func waitForCrewShown(_ name: String, timeout: TimeInterval = 120,
                          file: StaticString = #filePath, line: UInt = #line) {
        let shown = app.descendants(matching: .any).matching(NSPredicate(
            format: "(identifier == 'crews.shown' AND (label CONTAINS %@ OR value == %@)) OR (elementType == \(XCUIElement.ElementType.staticText.rawValue) AND label == %@)",
            name, name, name)).firstMatch
        let error = element("crews.error")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if error.exists {
                screenshot("FAILED-crew-error")
                XCTFail("Your Crews shows an error: \(error.label)", file: file, line: line)
                return
            }
            if shown.exists { return }
            app.swipeDown(velocity: .fast)   // the Crew section is at the top
            Thread.sleep(forTimeInterval: 1)
        }
        screenshot("FAILED-crew-\(name)")
        XCTFail("\(name) never showed on Your Crews", file: file, line: line)
    }

    // MARK: Crew on screen

    /// Picks the Crew on screen with the switcher (shown with 2+ Crews) on the current tab.
    func switchCrew(to name: String) {
        expect(element("crews.switcher"), "the Crew switcher").tap()
        expect(app.buttons[name], timeout: 10, "\(name) in the Crew switcher").tap()
        expect(app.navigationBars[name], timeout: 15, "\(name) on screen")
    }

    // MARK: Feed

    func openFeed() {
        openTab("Feed")
    }

    func photoCard(caption: String) -> XCUIElement {
        element("feed.caption", containing: caption)
    }

    // MARK: Camera

    func takePhotoFromFeed() {
        expect(element("feed.checkIn"), timeout: 30, "the 'You're in \(E2E.className)' check-in prompt").tap()
        let shutter = expect(element("camera.shutter"), "the camera shutter")
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: shutter)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 15), .completed, "The shutter never became enabled")
        screenshot("camera")
        shutter.tap()
        expect(element("camera.saved"), "Saved to your archive")
    }

    func crewTick(_ name: String) -> XCUIElement { element("camera.crew.\(name)") }

    // MARK: Home

    /// The class's row under Recent sessions, with this status. A list row reads as one element
    /// ("E2E Lab, test, Verified, Tue 22 Dec…"), so both are looked for in one label.
    func sessionRow(_ className: String, status: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", className, status))
            .firstMatch
    }
}
