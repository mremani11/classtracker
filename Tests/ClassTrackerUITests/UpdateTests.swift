import XCTest

/// Installing the new version over the old one, without deleting it (scripts/e2e/run-update.sh). No test
/// mode and no Firebase: both apps are the Release build, opened like a person would.
///
/// 1. `test1_oldApp`, on the app as it was at the commit in the script: setup, and a class in the timetable.
///    The script then opens it once more, sends it to the background and installs the new version over it.
/// 2. `test2_newApp`: it opens on its first screen, setup stays done, the class is still there, and it opens
///    again from the background and after it was closed there.
final class UpdateTests: XCTestCase {
    private static let className = "BIO 201"

    @MainActor
    func test1_oldApp() {
        continueAfterFailure = false
        let old = TendanceApp(self, step: "old", isOldApp: true)
        old.launch(testMode: false)
        old.tap(old.button("Skip for now"), "the old app's Skip for now")
        let recap = old.button("Close recap")
        if recap.waitForExistence(timeout: 6) { recap.tap() }
        old.see(old.button("Home"), above: false, "the old app's tab bar")
        old.screenshot("home")

        // A class on every weekday, at a place picked on the map.
        old.tap(old.button("Timetable"), above: false, "the old Timetable tab")
        old.tap(old.button("Add class"), "Add class")
        old.type(Self.className, into: old.app.textFields["Name (e.g. Bio 101)"], "the class's name")
        old.tap(old.button("Choose on map…"), "Choose on map")
        let use = old.button("Use this place")
        XCTAssertTrue(use.waitForExistence(timeout: 20), "The map didn't open")
        for _ in 0..<5 where !use.isEnabled {
            Thread.sleep(forTimeInterval: 3)   // the map has to be there before a tap means a place
            old.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
            Thread.sleep(forTimeInterval: 1)
        }
        old.screenshot("place")
        XCTAssertTrue(use.isEnabled, "No pin on the map")
        use.tap()
        for day in ["Mon", "Tue", "Wed", "Thu", "Fri"] { old.tap(old.button(day), day) }
        old.screenshot("class")
        old.tap(old.button("Save"), "Save")
        old.see(old.reading(Self.className), "the class in the old timetable")
        old.screenshot("timetable")

        // My own classes instead of the made-up ones.
        old.tap(old.button("Settings"), above: false, "the old Settings tab")
        old.tap(old.reading("Debug settings"), "Debug settings")
        let fake = old.see(old.app.switches["Use fake data"].firstMatch, "Use fake data")
        fake.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(fake.value as? String, "0", "Use fake data should be off now")
        old.tap(old.button("Home"), above: false, "the old Home tab")
        Thread.sleep(forTimeInterval: 3)
        old.screenshot("home-own-classes")
    }

    @MainActor
    func test2_newApp() {
        continueAfterFailure = false
        let new = TendanceApp(self, step: "new")
        new.launch(testMode: false)
        expectFirstScreen(new, "after the update")

        new.openTab("Me")
        new.see(new.reading("BIO"), "the class from the old app on Me")
        new.screenshot("me")
        new.tap(new.element("me.settings"), "the Settings button on Me")
        new.screenshot("settings")
        new.tap(new.reading("Timetable", as: .button), "Timetable")
        new.see(new.reading(Self.className), "the class from the old app in the timetable")
        new.screenshot("timetable")

        // To the background and back.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 5)
        new.app.activate()
        XCTAssertTrue(new.app.wait(for: .runningForeground, timeout: 30), "It didn't come back from the background")
        new.see(new.reading(Self.className), "the timetable, back from the background")
        new.screenshot("back-from-background")

        // iOS closed it while it was in the background.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        new.app.terminate()
        new.launch(testMode: false)
        expectFirstScreen(new, "opened again")
    }

    /// The tab bar and Home, not setup and not a black screen.
    @MainActor
    private func expectFirstScreen(_ new: TendanceApp, _ when: String) {
        let bar = new.element("tab.home")
        let isThere = bar.waitForExistence(timeout: 30)
        new.closeNewBadgeIfShown()
        new.screenshot(when)
        XCTAssertFalse(new.isScreenBlack, "The screen is black \(when)")
        XCTAssertFalse(new.element("setup.continue").exists, "It asks for setup again \(when)")
        XCTAssertTrue(isThere, "No tab bar \(when)")
        new.see(bar, above: false, "the tab bar \(when)")
    }
}
