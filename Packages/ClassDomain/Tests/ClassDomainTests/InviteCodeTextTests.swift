import XCTest
@testable import ClassDomain

final class InviteCodeTextTests: XCTestCase {
    func testTheCodeInWhatWasCopied() {
        XCTAssertEqual(InviteCode.find(in: "Jo saved you a seat in Lab Rats. Open Tendance and type K7M 4QX"), "K7M4QX")
        XCTAssertEqual(InviteCode.find(in: "Jo saved you a seat in THE BET. Open Tendance and type K7M 4QX."), "K7M4QX",
                       "a Crew's name in capitals isn't the code")
        XCTAssertEqual(InviteCode.find(in: "k7m 4qx\n"), "K7M4QX")
        XCTAssertEqual(InviteCode.find(in: "K7M-4QX"), "K7M4QX")
        XCTAssertEqual(InviteCode.find(in: "Join my Tendance Crew “Lab Rats”. The code is K7M-4QX.\n\n1. Open Tendance."), "K7M4QX",
                       "the invitation from before")
        XCTAssertEqual(InviteCode.find(in: "type K7M4QX now"), "K7M4QX")
        for nothing in ["", "see you in class", "Open Tendance", "K7M 4Q", "K7M 4QX2", "K7M 4Q0"] {
            XCTAssertNil(InviteCode.find(in: nothing), nothing)
        }
    }

    func testTyping() {
        var field = ""
        for (key, expected) in [("k", "K"), ("7", "K7"), ("m", "K7M"), (" ", "K7M"), ("4", "K7M4"), ("0", "K7M4"), ("q", "K7M4Q"), ("x", "K7M4QX"),
                                ("z", "K7M4QX")] {
            field = InviteCode.typed(field + key)
            XCTAssertEqual(field, expected, "after \(key)")
        }
        XCTAssertEqual(InviteCode.typed("Jo saved you a seat in Lab Rats. Open Tendance and type K7M 4QX"), "K7M4QX")
        XCTAssertEqual(InviteCode.typed("see you in class tomorrow"), "", "not SEEYUN")
    }

    func testLookAlikes() {
        for c in "ilo01ILO" { XCTAssertTrue(InviteCode.hasLookAlike("K7\(c)"), "\(c)") }
        XCTAssertFalse(InviteCode.hasLookAlike("K7M 4QX"))
        XCTAssertFalse(InviteCode.hasLookAlike("Jo saved you a seat in Lab Rats"), "a message, not typing")
    }

    func testShownWithASpaceAndTypedBack() {
        XCTAssertEqual(InviteCode.display("K7M4QX"), "K7M 4QX")
        XCTAssertEqual(InviteCode.normalize(InviteCode.display("K7M4QX")), "K7M4QX")
    }
}
