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

    // MARK: After a post that only some Crews got

    /// "All crews" with three Crews, and the last one failed: it is ticked, and can be unticked.
    func testAPartialPostToAllCrewsTicksTheRest() {
        var a = PhotoAudience(crews: Array(ten.prefix(3)), picked: [])
        a.markPosted(["lab", "roo"])
        XCTAssertEqual(a.chosen, ["c3"])
        XCTAssertTrue(a.isTicked("c3"), "the list shows what \"Try again\" sends")
        XCTAssertFalse(a.isTicked("lab"))
        XCTAssertTrue(a.isPosted("lab"))
        XCTAssertEqual(titles(a), ["Crew 3"], "\"All crews\" would say more than is sent")
        XCTAssertEqual(selected(a), ["Crew 3"])
        XCTAssertEqual(a.hint, "Goes to Crew 3. 2 crews already have it.")
        XCTAssertEqual(a.doneTitle, "Show Crew 3 too")

        a.toggle("c3")
        XCTAssertEqual(a.chosen, [], "nothing ticked is nobody now, not everyone")
        XCTAssertEqual(titles(a), ["Choose crews"])
        XCTAssertEqual(selected(a), [])
        XCTAssertEqual(a.hint, "2 crews have it. Crew 3 will see you went, not the photo.")
        XCTAssertEqual(a.doneTitle, "No more crews")

        a.toggle("lab")
        XCTAssertEqual(a.chosen, [], "a Crew that has it can't be ticked again")
    }

    func testAPartialPostWithTwoCrews() {
        var a = PhotoAudience(crews: [lab, roo], picked: [])
        a.markPosted(["lab"])
        XCTAssertEqual(titles(a), ["Lab Rats", "Roomies"])
        XCTAssertEqual(a.buttons.map(\.isPosted), [true, false])
        XCTAssertEqual(selected(a), ["Roomies"])
        XCTAssertEqual(a.chosen, ["roo"])
        XCTAssertEqual(a.hint, "Goes to Roomies. Lab Rats already has it.")

        a.press(a.buttons[1])
        XCTAssertEqual(a.chosen, [], "tapping it again leaves it out")
        XCTAssertEqual(a.hint, "Lab Rats has it. Roomies will see you went, not the photo.")
        a.press(a.buttons[0])
        XCTAssertEqual(a.chosen, [])
        a.press(a.buttons[1])
        XCTAssertEqual(a.chosen, ["roo"])
    }

    func testAPartialPostToSomeOfTenCrews() {
        var a = PhotoAudience(crews: ten, picked: ["lab", "roo", "c4"])
        a.markPosted(["roo"])
        XCTAssertEqual(a.chosen, ["lab", "c4"], "only the ticked ones, never the seven others")
        XCTAssertEqual(titles(a), ["2 crews"])
        XCTAssertEqual(a.hint, "Goes to 2 crews. 7 crews will see you went, not the photo.")
        XCTAssertEqual(a.doneTitle, "Show 2 more crews")
        a.markPosted(["lab", "c4"])
        XCTAssertEqual(a.chosen, [])
        XCTAssertEqual(a.hint, "3 crews have it. 7 crews will see you went, not the photo.")

        var all = PhotoAudience(crews: ten, picked: [])
        all.markPosted(ten.map(\.id).filter { $0 != "c9" })
        XCTAssertEqual(all.chosen, ["c9"])
        XCTAssertEqual(all.hint, "Goes to Crew 9. 9 crews already have it.")
    }

    func testOneCrewThatGotIt() {
        var a = PhotoAudience(crews: [lab], picked: [])
        a.markPosted([])
        XCTAssertEqual(a.chosen, ["lab"], "it failed there: still everyone")
        XCTAssertEqual(titles(a), ["All crews", "Lab Rats"])
        a.markPosted(["lab"])
        XCTAssertEqual(a.chosen, [])
        XCTAssertEqual(a.hint, "Lab Rats has it")
    }

    func testTheChoiceSurvivesARebuild() {
        var a = PhotoAudience(crews: ten, picked: [])
        a.markPosted(["lab"])
        XCTAssertEqual(PhotoAudience(crews: ten, picked: a.picked, posted: a.posted), a)
        for id in a.chosen { a.toggle(id) }
        XCTAssertEqual(PhotoAudience(crews: ten, picked: a.picked, posted: a.posted).chosen, [])
        // The Crew that failed is gone (I left it): nothing more to send.
        let left = PhotoAudience(crews: [lab], picked: ["roo"], posted: ["lab"])
        XCTAssertEqual(left.chosen, [])
    }

    /// In every state after a partial post, with one to four Crews: what is ticked or selected is what
    /// is sent, and a Crew that has the photo is never sent it again or said not to get it.
    func testWhatItSaysIsWhatIsSent() {
        for count in 1...4 {
            let crews = Array(ten.prefix(count)), ids = crews.map(\.id)
            func subset(_ bits: Int) -> [String] { ids.indices.filter { bits & (1 << $0) != 0 }.map { ids[$0] } }
            for posted in 1..<(1 << count) {
                for ticks in 0..<(1 << count) {
                    let a = PhotoAudience(crews: crews, picked: subset(ticks), posted: Set(subset(posted)))
                    let has = Set(subset(posted))
                    XCTAssertEqual(a.chosen, ids.filter(a.isTicked))
                    XCTAssertTrue(has.isDisjoint(with: a.chosen))
                    XCTAssertFalse(a.buttons.contains { $0.kind == .everyone })
                    if !a.usesList {
                        XCTAssertEqual(a.buttons.filter(\.isSelected).map(\.kind), a.chosen.map { .crew($0) })
                    } else {
                        XCTAssertEqual(selected(a).isEmpty, a.chosen.isEmpty)
                    }
                    let left = crews.filter { !has.contains($0.id) && !a.chosen.contains($0.id) }
                    let who = left.count == 1 ? left[0].name : "\(left.count) crews"
                    XCTAssertEqual(a.hint.contains("not the photo"), !left.isEmpty)
                    if !left.isEmpty { XCTAssertTrue(a.hint.hasSuffix("\(who) will see you went, not the photo."), a.hint) }
                }
            }
        }
    }
}
