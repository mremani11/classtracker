import XCTest
import ClassDomain
@testable import ClassSync

final class JoinFlowTests: XCTestCase {
    private let labRats = CrewMembership(groupID: "lab", groupName: "Lab Rats", inviteCode: "K7M4QX")

    func testStartingACrewTheFirstTime() {
        var flow = JoinFlow()
        XCTAssertEqual(flow.step, .welcome)
        flow.choose(.start)
        XCTAssertEqual(flow.step, .nameCrew)
        XCTAssertEqual(flow.name("   ", knowsMe: false), .invalid)
        XCTAssertEqual(flow.step, .nameCrew)
        XCTAssertEqual(flow.name("  Lab   Rats ", knowsMe: false), .moved)
        XCTAssertEqual(flow.crewName, "Lab Rats")
        XCTAssertEqual(flow.step, .you)
        XCTAssertEqual(flow.sitDown(as: ""), .invalid)
        XCTAssertEqual(flow.sitDown(as: "Ana"), .enter)
        XCTAssertEqual(flow.step, .you, "until the Crew is there")
        flow.entered(labRats)
        XCTAssertEqual(flow.step, .seats)
        XCTAssertFalse(flow.isInviteSent)
        flow.inviteSent()
        XCTAssertTrue(flow.isInviteSent)
        flow.afterTimetable(hasClasses: true, canAskForReminders: true)
        XCTAssertEqual(flow.step, .reminders)
        flow.finish()
        XCTAssertEqual(flow.step, .finished)
    }

    func testJoiningByCode() {
        var flow = JoinFlow()
        flow.choose(.code)
        XCTAssertEqual(flow.step, .code)
        XCTAssertEqual(flow.found("K7M", knowsMe: false), .invalid)
        XCTAssertEqual(flow.found("k7m-4qx", knowsMe: false), .moved)
        XCTAssertEqual(flow.inviteCode, "K7M4QX")
        XCTAssertEqual(flow.step, .you)
        flow.entered(labRats)
        XCTAssertEqual(flow.step, .youAreIn)
    }

    func testKnownPeopleSkipTheirPictureAndName() {
        var start = JoinFlow(.start), code = JoinFlow(.code)
        XCTAssertEqual(start.step, .nameCrew, "no welcome inside the app")
        XCTAssertEqual(code.step, .code)
        XCTAssertEqual(start.name("Roomies", knowsMe: true), .enter)
        XCTAssertEqual(code.found("K7M4QX", knowsMe: true), .enter)
        XCTAssertEqual(start.step, .nameCrew, "it stays until the Crew is there, for a try again")
    }

    func testBack() {
        var flow = JoinFlow()
        XCTAssertFalse(flow.canGoBack)
        flow.choose(.code)
        _ = flow.found("K7M4QX", knowsMe: false)
        flow.back()
        XCTAssertEqual(flow.step, .code)
        flow.back()
        XCTAssertEqual(flow.step, .welcome)
        flow.choose(.start)
        _ = flow.name("Lab Rats", knowsMe: false)
        flow.back()
        XCTAssertEqual(flow.step, .nameCrew)
        XCTAssertEqual(flow.crewName, "Lab Rats", "still typed")
        XCTAssertFalse(JoinFlow(.start).canGoBack, "inside the app it closes")
        flow.entered(labRats)
        flow.back()
        XCTAssertEqual(flow.step, .seats, "no way back out of a Crew")
    }

    func testRemindersOnlyAfterAClassAndOnlyIfNeverAsked() {
        for (classes, canAsk) in [(false, true), (true, false), (false, false)] {
            var flow = JoinFlow()
            flow.choose(.start)
            flow.entered(labRats)
            flow.afterTimetable(hasClasses: classes, canAskForReminders: canAsk)
            XCTAssertEqual(flow.step, .finished)
        }
    }

    func testGoingOnAfterTheAppWasClosed() throws {
        let crews = CrewList(crews: [labRats])
        XCTAssertEqual(JoinFlow.resuming(nil, crews: crews).step, .welcome)

        var halfway = JoinFlow()
        halfway.choose(.start)
        _ = halfway.name("Lab Rats", knowsMe: false)
        let saved = try JSONDecoder().decode(JoinFlow.self, from: JSONEncoder().encode(halfway))
        XCTAssertEqual(saved, halfway)
        XCTAssertEqual(JoinFlow.resuming(saved, crews: CrewList()).step, .you)

        halfway.entered(labRats)
        XCTAssertEqual(JoinFlow.resuming(halfway, crews: crews).step, .seats)
        XCTAssertEqual(JoinFlow.resuming(halfway, crews: CrewList()).step, .welcome, "not in that Crew any more")
        XCTAssertEqual(JoinFlow.resuming(JoinFlow(.code), crews: crews).step, .welcome)
    }

    func testTryingAgainNeverMakesASecondCrew() {
        let start = CrewStart(groupID: "lab", memberID: "ana", groupName: "Lab Rats", inviteCode: "K7M4QX")
        XCTAssertEqual(start.state(codeLeadsTo: "lab", isWaiting: false), .arrived)
        XCTAssertEqual(start.state(codeLeadsTo: "lab", isWaiting: true), .onItsWay)
        XCTAssertEqual(start.state(codeLeadsTo: nil, isWaiting: false), .nowhere)
        XCTAssertEqual(start.state(codeLeadsTo: "other", isWaiting: false), .codeTaken)
        XCTAssertEqual(start.membership, labRats)
    }

    func testTheNameTypedLastIsKeptUntilTheCrewIsThere() throws {
        var start = CrewStart(groupID: "lab", memberID: "ana", groupName: "Lab Rats", inviteCode: "K7M4QX")
        start.want("Lab Rats")
        XCTAssertNil(start.wantedName)
        start.want("Roomies")
        XCTAssertEqual(start.membership, labRats, "what the server got")
        XCTAssertEqual(try JSONDecoder().decode(CrewStart.self, from: JSONEncoder().encode(start)).wantedName, "Roomies")
        start.send(as: "Roomies")
        XCTAssertEqual(start.groupName, "Roomies")
        XCTAssertNil(start.wantedName)

        let old = Data(#"{"groupID":"lab","memberID":"ana","groupName":"Lab Rats","inviteCode":"K7M4QX"}"#.utf8)
        let saved = try JSONDecoder().decode(CrewStart.self, from: old)
        XCTAssertEqual(saved.membership, labRats, "saved by an older version")
        XCTAssertNil(saved.wantedName)
    }

    func testFindingACrewByItsName() {
        let crews = CrewList(crews: [labRats])
        XCTAssertEqual(crews.named("lab rats"), labRats)
        XCTAssertEqual(crews.named("L\u{e4}b Rats"), labRats)
        XCTAssertNil(crews.named("Lab"))
        XCTAssertNil(crews.named("Lab Rats", besides: "lab"))

        let newer = CrewMembership(groupID: "lab2", groupName: "Lab rats", inviteCode: "ABCDEF")
        let two = CrewList(crews: [labRats, newer])
        XCTAssertEqual(two.named("Lab Rats"), newer)
        XCTAssertEqual(two.named("Lab Rats", besides: "lab2"), labRats)
    }

    func testNobodyChangesSeats() {
        var seats = Seats.arrange([], members: ["ben", "ana"], me: "ana")
        XCTAssertEqual(seats, ["ana", "ben"])
        seats = Seats.arrange(seats, members: ["ada", "ana", "ben", "cy"], me: "ana")
        XCTAssertEqual(seats, ["ana", "ben", "ada", "cy"])
        seats = Seats.arrange(seats, members: ["ada", "ana", "cy"], me: "ana")
        XCTAssertEqual(seats, ["ana", "ada", "cy"], "somebody left")
        XCTAssertEqual(Seats.arrange([], members: ["ben"], me: nil), ["ben"])
    }
}
