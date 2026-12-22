import XCTest

final class CalendarLoopTests: XCTestCase {
    static let file = "/tmp/tendance-calendar-diag.txt"

    @MainActor func testAllowingCalendars() {
        continueAfterFailure = true
        for round in 1...10 {
            try? FileManager.default.removeItem(atPath: Self.file)
            let t = TendanceApp(self, step: "cal")
            t.app.resetAuthorizationStatus(for: .calendar)
            t.launch(settings: ["setup.done": "<true/>", "badges.seen.v1.fake": "<array/>"])
            t.closeNewBadgeIfShown(wait: 6)
            t.openTab("Me")
            t.tap(t.element("me.settings"), "Settings")
            t.tap(t.reading("Timetable", as: .button), "Timetable")
            t.tap(t.button("Bring in your timetable"), "Bring in")
            t.tap(t.reading("Apple Calendar", as: .button), "Apple Calendar")
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"]
            let asked = allow.waitForExistence(timeout: 20)
            if asked { allow.tap() }
            let came = t.reading("Which events are classes?").waitForExistence(timeout: 25)
            print("DIAG round \(round): asked=\(asked) came=\(came)")
            for line in ((try? String(contentsOfFile: Self.file, encoding: .utf8)) ?? "no file").split(separator: "\n") { print("DIAG   \(line)") }
        }
        XCTFail("keep the log")
    }
}
