import XCTest
@testable import ClassDomain

/// "Who sees this photo": the buttons, the tick list and the words, as in the camera mockups.
final class PhotoAudienceTests: XCTestCase {
    private let lab = PhotoAudience.Crew(id: "lab", name: "Lab Rats")
    private let roo = PhotoAudience.Crew(id: "roo", name: "Roomies")
    private var ten: [PhotoAudience.Crew] {
        [lab, roo] + (3...10).map { PhotoAudience.Crew(id: "c\($0)", name: "Crew \($0)") }
    }

    private func titles(_ a: PhotoAudience) -> [String] { a.buttons.map(\.title) }
    private func selected(_ a: PhotoAudience) -> [String] { a.buttons.filter(\.isSelected).map(\.title) }

    func testTwoCrewsHaveOneButtonEach() {
        var a = PhotoAudience(crews: [lab, roo], picked: [])
        XCTAssertFalse(a.usesList)
        XCTAssertEqual(titles(a), ["All crews", "Lab Rats", "Roomies"])
        XCTAssertEqual(selected(a), ["All crews"])
        XCTAssertEqual(a.chosen, ["lab", "roo"], "nothing picked means every Crew")
        XCTAssertEqual(a.hint, "Everyone in your crews sees it")

        a.press(a.buttons[1])
        XCTAssertEqual(selected(a), ["Lab Rats"])
        XCTAssertEqual(a.chosen, ["lab"])
        XCTAssertEqual(a.hint, "Roomies will see you went, not the photo")

        a.press(a.buttons[2])
        XCTAssertEqual(a.chosen, ["roo"], "one or the other, never both ticked")
        a.press(a.buttons[0])
        XCTAssertEqual(selected(a), ["All crews"])
        XCTAssertEqual(a.chosen, ["lab", "roo"])
    }

    func testOneCrew() {
        var a = PhotoAudience(crews: [lab], picked: [])
        XCTAssertEqual(titles(a), ["All crews", "Lab Rats"])
        XCTAssertEqual(selected(a), ["All crews"])
        XCTAssertEqual(a.hint, "Everyone in Lab Rats sees it")
        a.press(a.buttons[1])
        XCTAssertEqual(selected(a), ["Lab Rats"], "a tap always shows")
        XCTAssertEqual(a.chosen, ["lab"])
        XCTAssertEqual(a.hint, "Everyone in Lab Rats sees it")
    }

    func testNoCrew() {
        let a = PhotoAudience(crews: [], picked: ["gone"])
        XCTAssertEqual(a.buttons, [])
        XCTAssertEqual(a.chosen, [])
        XCTAssertEqual(a.hint, "")
    }

    func testFromThreeCrewsThereIsAList() {
        var a = PhotoAudience(crews: ten, picked: [])
        XCTAssertTrue(a.usesList)
        XCTAssertTrue(PhotoAudience(crews: Array(ten.prefix(3)), picked: []).usesList)
        XCTAssertEqual(titles(a), ["All crews", "Choose crews"])
        XCTAssertEqual(a.buttons.map(\.opensList), [false, true])
        XCTAssertEqual(selected(a), ["All crews"])
        XCTAssertFalse(a.isTicked("lab"), "the list starts empty: nothing ticked is every Crew")
        XCTAssertEqual(a.doneTitle, "Keep all crews")

        a.toggle("lab")
        XCTAssertTrue(a.isTicked("lab"))
        XCTAssertEqual(titles(a), ["All crews", "Lab Rats"])
        XCTAssertEqual(selected(a), ["Lab Rats"])
        XCTAssertEqual(a.doneTitle, "Show Lab Rats only")
        XCTAssertEqual(a.hint, "Your other 9 crews will see you went, not the photo")

        a.toggle("c4")
        a.toggle("roo")
        XCTAssertEqual(a.chosen, ["lab", "roo", "c4"], "in Crew order")
        XCTAssertEqual(titles(a), ["All crews", "3 crews"])
        XCTAssertEqual(a.doneTitle, "Show 3 crews")

        a.press(a.buttons[1])
        XCTAssertEqual(a.chosen, ["lab", "roo", "c4"], "opening the list changes nothing")
        XCTAssertEqual(PhotoAudience(crews: ten, picked: a.picked), a)
        a.press(a.buttons[0])
        XCTAssertEqual(a.chosen.count, 10)
        XCTAssertFalse(a.isTicked("lab"))
    }

    func testTickingEveryCrewIsAllCrewsAndKeepsTheTicks() {
        var a = PhotoAudience(crews: Array(ten.prefix(3)), picked: ["lab", "roo"])
        XCTAssertEqual(a.hint, "Crew 3 will see you went, not the photo")
        a.toggle("c3")
        XCTAssertTrue(a.isEveryone)
        XCTAssertTrue(a.isTicked("lab"), "ticks don't vanish under the finger")
        XCTAssertEqual(a.doneTitle, "Keep all crews")
        XCTAssertEqual(selected(a), ["All crews"])
        a.toggle("lab")
        XCTAssertEqual(a.chosen, ["roo", "c3"])
        a.toggle("roo")
        a.toggle("c3")
        XCTAssertEqual(a.chosen.count, 3, "unticking the last one is every Crew again")
    }

    func testCrewsILeftAreForgotten() {
        let a = PhotoAudience(crews: [lab, roo], picked: ["gone", "roo"])
        XCTAssertEqual(a.chosen, ["roo"])
        XCTAssertEqual(PhotoAudience(crews: [lab, roo], picked: ["gone"]).chosen, ["lab", "roo"])
    }

    func testTheRestAfterAPartialPost() {
        let a = PhotoAudience(crews: ten, picked: ["lab", "roo", "c4"])
        XCTAssertEqual(a.remaining(posted: []), ["lab", "roo", "c4"])
        XCTAssertEqual(a.remaining(posted: ["roo"]), ["lab", "c4"], "never posted twice")
        XCTAssertEqual(a.remaining(posted: ["lab", "roo", "c4"]), [])
    }
}
