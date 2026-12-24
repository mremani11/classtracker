import XCTest
@testable import ClassSync

final class SyncProblemTests: XCTestCase {
    private func auth(_ code: Int, _ details: String = "") -> SyncProblem {
        SyncProblem(domain: SyncProblem.authDomain, code: code, details: details)
    }

    private func database(_ code: Int, _ details: String = "") -> SyncProblem {
        SyncProblem(domain: SyncProblem.databaseDomain, code: code, details: details)
    }

    /// "This operation is restricted to administrators only", as the owner's phone said.
    func testSignUpSwitchedOff() {
        let problem = auth(17085, "This operation is restricted to administrators only.")
        XCTAssertEqual(problem.kind, .setupOff)
        XCTAssertEqual(problem.code, "AUTH-17085")
        XCTAssertFalse(problem.message.contains("administrators"))
        XCTAssertTrue(problem.ownerHint.contains("Anonymous"))
        XCTAssertTrue(problem.ownerHint.contains("User actions"))
    }

    func testSigningIn() {
        XCTAssertEqual(auth(17020).kind, .offline)
        for code in [17006, 17023, 17028] { XCTAssertEqual(auth(code).kind, .setupOff, "\(code)") }
        for code in [17010, 17052] { XCTAssertEqual(auth(code).kind, .tooManyTries, "\(code)") }
        for code in [17005, 17011, 17017, 17021] { XCTAssertEqual(auth(code).kind, .noPermission, "\(code)") }
        XCTAssertEqual(auth(17999, "message = CONFIGURATION_NOT_FOUND").kind, .setupOff)
        XCTAssertEqual(auth(17999, "An internal error has occurred").kind, .unknown)
        XCTAssertEqual(auth(17995).kind, .unknown)
    }

    /// FirebaseAuth gives one number for all of these. A SideStore install changes the bundle ID, which a
    /// restricted key refuses.
    func testTheOwnersHintTellsTheSetupsApart() {
        let bundle = "Requests from this iOS client application com.classtracker.app.ABCDE12345 are blocked."
        for key in [auth(17999, bundle), auth(17999, "reason = API_KEY_SERVICE_BLOCKED"), auth(17028), database(7, bundle)] {
            XCTAssertEqual(key.kind, .setupOff, key.code)
            XCTAssertTrue(key.ownerHint.contains("API key was refused"), key.code)
        }
        XCTAssertEqual(auth(17999, bundle).code, "AUTH-17999-KEY")
        let disabled = auth(17999, "Identity Toolkit API has not been used in project 1 before or it is disabled.")
        XCTAssertEqual(disabled.code, "AUTH-17999-API")
        XCTAssertEqual(disabled.kind, .setupOff)
        XCTAssertTrue(disabled.ownerHint.contains("Identity Toolkit"))
        let never = auth(17999, "CONFIGURATION_NOT_FOUND")
        XCTAssertEqual(never.code, "AUTH-17999")
        XCTAssertTrue(never.ownerHint.contains("Get started"))
        XCTAssertEqual(database(7).code, "DB-7")
        XCTAssertTrue(database(7).ownerHint.contains("rules"))
    }

    func testTheDatabase() {
        XCTAssertEqual(database(14).kind, .offline)
        XCTAssertEqual(database(4).kind, .offline)
        XCTAssertEqual(database(7, "Missing or insufficient permissions.").kind, .noPermission)
        XCTAssertEqual(database(7, "Cloud Firestore API has not been used in project 1 before or it is disabled.").kind, .setupOff)
        XCTAssertEqual(database(16).kind, .noPermission)
        XCTAssertEqual(database(8, "Quota exceeded.").kind, .dailyLimit)
        XCTAssertEqual(database(5, "The database (default) does not exist for project x").kind, .setupOff)
        XCTAssertEqual(database(5, "No document to update").kind, .unknown, "a missing document isn't the setup")
        XCTAssertEqual(database(13).kind, .unknown)
    }

    func testEverythingElse() {
        XCTAssertEqual(SyncProblem(domain: NSURLErrorDomain, code: -1009).kind, .offline)
        XCTAssertEqual(SyncProblem(domain: "NSCocoaErrorDomain", code: 260).kind, .unknown)
    }

    /// Friends get a sentence and what to do, without anything technical.
    func testTheWordsArePlain() {
        let one: [SyncProblem] = [database(14), auth(17085), database(7), database(8), auth(17010), auth(1)]
        XCTAssertEqual(Set(one.map(\.kind)), Set(SyncProblem.Kind.allCases))
        XCTAssertEqual(Set(one.map(\.message)).count, one.count)
        for problem in one {
            XCTAssertEqual(problem.errorDescription, problem.message)
            for word in ["Firebase", "Firestore", "Auth", "error", problem.code] {
                XCTAssertFalse(problem.message.contains(word), "\(word) in: \(problem.message)")
            }
            XCTAssertTrue(problem.message.lowercased().contains("try again"), problem.message)
        }
    }

    func testItCanBeSaved() throws {
        let problem = auth(17085)
        XCTAssertEqual(try JSONDecoder().decode(SyncProblem.self, from: JSONEncoder().encode(problem)), problem)
    }
}
