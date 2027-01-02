import XCTest
import ClassDomain
@testable import ClassSync

final class JoinFlowTests: XCTestCase {
    private let labRats = CrewMembership(groupID: "lab", groupName: "Lab Rats", inviteCode: "K7M4QX")

    func testStartingACrewTheFirstTime() {
        var flow = JoinFlow()
        XCTAssertEqual(flow.step, .welcome)
        XCTAssertEqual(flow.choose(.start, me: "  "), .invalid, "my name comes first")
        XCTAssertEqual(flow.step, .welcome)
        XCTAssertEqual(flow.choose(.start, me: " Ana "), .moved)
        XCTAssertEqual(flow.myName, "Ana")
        XCTAssertEqual(flow.step, .nameCrew)
        XCTAssertEqual(flow.name("   ", me: "Ana", hasClasses: false), .invalid)
        XCTAssertEqual(flow.name("Lab Rats", me: "", hasClasses: false), .invalid, "the name was taken out again")
        XCTAssertEqual(flow.name("  Lab   Rats ", me: "Ana", hasClasses: false), .enter)
        XCTAssertEqual(flow.crewName, "Lab Rats")
        XCTAssertEqual(flow.step, .nameCrew, "until the Crew is there, for a try again")
        flow.entered(labRats, hasClasses: false)
        XCTAssertEqual(flow.step, .classes, "nothing in between")
        flow.finish()
        XCTAssertEqual(flow.step, .finished, "Do this later")
    }

    func testJoiningByCode() {
        var flow = JoinFlow()
        _ = flow.choose(.code, me: "Ben")
        XCTAssertEqual(flow.step, .code)
        XCTAssertEqual(flow.found("K7M", me: "Ben"), .invalid)
        XCTAssertEqual(flow.found("k7m-4qx", me: " "), .invalid)
        XCTAssertEqual(flow.found("k7m-4qx", me: "Ben"), .enter)
        XCTAssertEqual(flow.inviteCode, "K7M4QX")
        flow.entered(labRats, hasClasses: false)
        XCTAssertEqual(flow.step, .classes)
    }

    func testInsideTheApp() {
        var start = JoinFlow(.start), code = JoinFlow(.code)
        XCTAssertEqual(start.step, .nameCrew, "no welcome inside the app")
        XCTAssertEqual(code.step, .code)
        XCTAssertFalse(start.canGoBack, "it closes")
        XCTAssertEqual(start.name("Roomies", me: "Ana", hasClasses: true), .enter)
        XCTAssertEqual(code.found("K7M4QX", me: "Ana"), .enter)
        start.entered(labRats, hasClasses: true)
        XCTAssertEqual(start.step, .finished, "not asked about classes again")
        code.entered(labRats, hasClasses: false)
        XCTAssertEqual(code.step, .classes, "there are none yet")
    }

    func testACrewImInAlreadyIsSaidFirst() {
        for (hasClasses, next) in [(true, JoinFlow.Step.finished), (false, .classes)] {
            var flow = JoinFlow(.code)
            flow.entered(labRats, wasIn: true, hasClasses: hasClasses)
            XCTAssertEqual(flow.step, .youAreIn)
            XCTAssertFalse(flow.canGoBack)
            flow.goOn(hasClasses: hasClasses)
            XCTAssertEqual(flow.step, next)
        }
        var twin = JoinFlow(.start)
        twin.entered(labRats, wasIn: true, hasClasses: false)
        XCTAssertEqual(twin.step, .classes, "I just chose it myself")
    }

    func testPageTwoStaysWithoutAClass() {
        var flow = JoinFlow(.code)
        flow.entered(labRats, hasClasses: false)
        flow.afterTimetable(hasClasses: false)
        XCTAssertEqual(flow.step, .classes)
        flow.afterTimetable(hasClasses: true)
        XCTAssertEqual(flow.step, .finished)
    }

    func testBackBeforeACrew() {
        var flow = JoinFlow()
        XCTAssertFalse(flow.canGoBack)
        _ = flow.choose(.start, me: "Ana")
        _ = flow.name("Lab Rats", me: "Ana", hasClasses: false)
        flow.back()
        XCTAssertEqual(flow.step, .welcome)
        _ = flow.choose(.start, me: "Ana")
        XCTAssertEqual(flow.crewName, "Lab Rats", "still typed")
    }

    func testBackFromPageTwoNeverMakesASecondCrew() {
        var flow = JoinFlow()
        _ = flow.choose(.start, me: "Ana")
        _ = flow.name("Lab Rats", me: "Ana", hasClasses: false)
        flow.entered(labRats, hasClasses: false)
        XCTAssertTrue(flow.canGoBack)
        flow.back()
        XCTAssertEqual(flow.step, .nameCrew)
        XCTAssertEqual(flow.crew, labRats)
        XCTAssertNil(flow.crewToRename)
        XCTAssertEqual(flow.name("Lab Rats", me: "Ana", hasClasses: false), .moved)
        XCTAssertEqual(flow.step, .classes)

        flow.back()
        XCTAssertEqual(flow.name("Roomies", me: "Ana", hasClasses: false), .enter)
        XCTAssertEqual(flow.crewToRename, labRats, "another name for the same Crew")

        var mine = JoinFlow()
        _ = mine.choose(.start, me: "Ana")
        mine.entered(labRats, wasIn: true, hasClasses: false)
        mine.back()
        XCTAssertEqual(mine.name("Roomies", me: "Ana", hasClasses: false), .enter)
        XCTAssertNil(mine.crewToRename, "one I had before keeps its name")
    }

    func testBackFromPageTwoAfterACode() {
        var flow = JoinFlow()
        _ = flow.choose(.code, me: "Ben")
        _ = flow.found("K7M4QX", me: "Ben")
        flow.entered(labRats, hasClasses: false)
        flow.back()
        XCTAssertEqual(flow.step, .code)
        XCTAssertFalse(flow.isIn("ABCDEF", hasClasses: false), "another code: ask the server")
        XCTAssertEqual(flow.step, .code)
        XCTAssertTrue(flow.isIn("k7m-4qx", hasClasses: false))
        XCTAssertEqual(flow.step, .classes)

        flow.back()
        flow.back()
        _ = flow.choose(.start, me: "Ben")
        _ = flow.name("Roomies", me: "Ben", hasClasses: false)
        XCTAssertNil(flow.crewToRename, "never a Crew somebody else made")
    }

    func testGoingOnAfterTheAppWasClosed() throws {
        let crews = CrewList(crews: [labRats])
        XCTAssertEqual(JoinFlow.resuming(nil, crews: crews, hasClasses: false).step, .welcome)

        var halfway = JoinFlow()
        _ = halfway.choose(.start, me: "Ana")
        _ = halfway.name("Lab Rats", me: "Ana", hasClasses: false)
        let saved = try JSONDecoder().decode(JoinFlow.self, from: JSONEncoder().encode(halfway))
        XCTAssertEqual(saved, halfway)
        XCTAssertEqual(JoinFlow.resuming(saved, crews: CrewList(), hasClasses: false), halfway)

        halfway.entered(labRats, hasClasses: false)
        XCTAssertEqual(JoinFlow.resuming(halfway, crews: crews, hasClasses: false).step, .classes)
        XCTAssertEqual(JoinFlow.resuming(halfway, crews: crews, hasClasses: true).step, .finished, "closed during the import")
        XCTAssertEqual(JoinFlow.resuming(halfway, crews: CrewList(), hasClasses: false).step, .welcome, "not in that Crew any more")
        XCTAssertEqual(JoinFlow.resuming(JoinFlow(.code), crews: crews, hasClasses: false).step, .welcome)
    }

    /// As the version with seven screens saved it, on each of them.
    func testUpdatingInTheMiddleOfTheOldScreens() throws {
        func old(_ step: String, way: String?, crew: Bool) throws -> JoinFlow {
            let way = way.map { #""way":"\#($0)","# } ?? ""
            let crew = crew ? #""crew":{"groupID":"lab","groupName":"Lab Rats","inviteCode":"K7M4QX"},"# : ""
            let json = #"{"isFirstTime":true,"step":"\#(step)",\#(way)\#(crew)"crewName":"Lab Rats","inviteCode":"K7M4QX","wasIn":false,"isInviteSent":true}"#
            return try JSONDecoder().decode(JoinFlow.self, from: Data(json.utf8))
        }
        let crews = CrewList(crews: [labRats])
        let cases: [(step: String, way: String?, crew: Bool, none: JoinFlow.Step, some: JoinFlow.Step)] = [
            ("welcome", nil, false, .welcome, .welcome),
            ("nameCrew", "start", false, .nameCrew, .nameCrew),
            ("code", "code", false, .code, .code),
            ("you", "start", false, .nameCrew, .nameCrew),
            ("you", "code", false, .code, .code),
            ("seats", "start", true, .classes, .finished),
            ("youAreIn", "code", true, .classes, .finished),
            ("reminders", "start", true, .finished, .finished),
        ]
        for c in cases {
            let saved = try old(c.step, way: c.way, crew: c.crew)
            for (hasClasses, step) in [(false, c.none), (true, c.some)] {
                let flow = JoinFlow.resuming(saved, crews: crews, hasClasses: hasClasses)
                XCTAssertEqual(flow.step, step, c.step)
                XCTAssertEqual(flow.crew, c.crew ? labRats : nil, c.step)
                XCTAssertEqual(flow.crewName, "Lab Rats", "what was typed stays")
                XCTAssertEqual(flow.inviteCode, "K7M4QX")
            }
        }
    }

    /// The old "seats" had the invite on them: friends may know the Crew by its name already.
    func testGoingBackNeverRenamesACrewFromTheOldScreens() throws {
        let old = Data(#"{"isFirstTime":true,"step":"seats","way":"start","crew":{"groupID":"lab","groupName":"Lab Rats","inviteCode":"K7M4QX"},"crewName":"Lab Rats","inviteCode":"","wasIn":false,"isInviteSent":true}"#.utf8)
        var flow = JoinFlow.resuming(try JSONDecoder().decode(JoinFlow.self, from: old), crews: CrewList(crews: [labRats]), hasClasses: false)
        XCTAssertNil(flow.isMadeHere)
        flow.back()
        XCTAssertEqual(flow.step, .nameCrew)
        XCTAssertEqual(flow.name("Lab Rats", me: "Ana", hasClasses: false), .moved, "the same name: on with that Crew, no second one")
        XCTAssertEqual(flow.crew, labRats)
        flow.back()
        XCTAssertEqual(flow.name("Roomies", me: "Ana", hasClasses: false), .enter)
        XCTAssertNil(flow.crewToRename, "it keeps its name")
        XCTAssertNil(flow.crew, "the next one is another Crew, also when its answer is lost")

        // The one made now is from these screens, also after the app was closed.
        let roomies = CrewMembership(groupID: "room", groupName: "Roomies", inviteCode: "R4T9WZ")
        flow.entered(roomies, hasClasses: false)
        flow = JoinFlow.resuming(try JSONDecoder().decode(JoinFlow.self, from: JSONEncoder().encode(flow)),
                                 crews: CrewList(crews: [labRats, roomies]), hasClasses: false)
        flow.back()
        XCTAssertEqual(flow.name("Night Owls", me: "Ana", hasClasses: false), .enter)
        XCTAssertEqual(flow.crewToRename, roomies)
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
}
