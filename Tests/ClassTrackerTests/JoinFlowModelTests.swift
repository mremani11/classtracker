import XCTest
import FirebaseFirestore
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Getting into a Crew: what the screens do with the server's answers, and what is saved.
@MainActor
final class JoinFlowModelTests: XCTestCase {
    private let labRats = CrewMembership(groupID: "lab", groupName: "Lab Rats", inviteCode: "K7M4QX")
    private var suites: [String] = []

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
    }

    private func defaults() -> UserDefaults {
        let suite = "ct-join-\(UUID().uuidString)"
        suites.append(suite)
        return UserDefaults(suiteName: suite)!
    }

    /// A server to answer as told.
    @MainActor
    private final class Server {
        var error: Error?
        var mine: CrewMembership?
        var finished: CrewMembership?
        /// Another Crew of mine that has the name I type.
        var twin: CrewMembership?
        var saveError: Error?
        var name = ""
        var calls: [String] = []
        var renames: [String] = []

        func answer(_ call: String, _ crew: CrewMembership) throws -> CrewMembership {
            calls.append(call)
            if let error { throw error }
            return crew
        }

        func actions(_ crew: CrewMembership) -> CrewActions {
            CrewActions(isConnected: true, myID: { "me" }, myName: { self.name }, saveName: {
                            if let error = self.saveError { throw error }
                            self.name = $0
                        },
                        find: { _ in
                            if let error = self.error { throw error }
                            return self.mine
                        },
                        create: { try self.answer("create \($0)", crew) },
                        join: { try self.answer("join \($0)", crew) },
                        finishStarted: { self.finished },
                        members: { _ in nil },
                        rename: {
                            self.renames.append($1)
                            return CrewMembership(groupID: $0.groupID, groupName: $1, inviteCode: $0.inviteCode)
                        },
                        named: { _, _ in self.twin })
        }
    }

    private func model(_ way: JoinFlow.Way?, _ server: Server, crews: CrewList = CrewList(), defaults: UserDefaults? = nil,
                       hasClasses: Bool = false) -> JoinFlowModel {
        JoinFlowModel(way, crews: crews, actions: server.actions(labRats), defaults: defaults ?? self.defaults(),
                      hasClasses: { hasClasses })
    }

    private func settled(_ model: JoinFlowModel, line: UInt = #line) async throws {
        for _ in 0..<500 where model.isBusy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.isBusy, line: line)
    }

    func testStartingACrewOfflineAndTryingAgain() async throws {
        let server = Server(), m = model(nil, server)
        XCTAssertTrue(m.asksMyName)
        m.choose(.start)
        XCTAssertEqual(m.flow.step, .welcome, "my name first")
        XCTAssertEqual(m.nameRequests, 1)
        XCTAssertNil(m.problem, "the cursor is in the field: nothing to say")
        m.me = String(repeating: "a", count: CircleNames.maxDisplayName + 1)
        m.choose(.start)
        XCTAssertNotNil(m.problem)
        m.me = "Ana"
        XCTAssertNil(m.problem)
        m.choose(.start)
        XCTAssertEqual(m.flow.step, .nameCrew)
        m.name(" ")
        XCTAssertNotNil(m.problem)
        m.me = " "
        m.name("Lab Rats")
        XCTAssertEqual(m.nameRequests, 2)
        XCTAssertTrue(server.calls.isEmpty)

        m.me = "Ana"
        server.error = URLError(.notConnectedToInternet)
        m.name("Lab Rats")
        XCTAssertTrue(m.isBusy)
        m.name("Lab Rats")   // a second tap does nothing
        try await settled(m)
        XCTAssertEqual(server.calls, ["create Lab Rats"])
        XCTAssertEqual(m.problem, SyncProblem(domain: NSURLErrorDomain, code: -1009).message)
        XCTAssertEqual(m.flow.step, .nameCrew)
        XCTAssertTrue(m.asksMyName, "the field doesn't vanish halfway")

        server.error = nil
        m.name("Lab Rats")
        try await settled(m)
        XCTAssertNil(m.problem)
        XCTAssertEqual(server.name, "Ana")
        XCTAssertEqual(m.flow.step, .classes)
        XCTAssertEqual(m.flow.crew, labRats)
    }

    /// Anonymous sign-in was off in Firebase; the owner switches it on while the app stays open.
    func testTryingAgainAfterTheSetupIsSwitchedOn() async throws {
        let off = NSError(domain: SyncProblem.authDomain, code: 17085,
                          userInfo: [NSLocalizedDescriptionKey: "This operation is restricted to administrators only."])
        let server = Server(), saved = defaults(), m = model(nil, server, defaults: saved)
        server.error = off
        m.me = "Ana"
        m.choose(.start)
        XCTAssertFalse(m.canTryAgain)
        for _ in 0..<2 {
            m.name("Lab Rats")
            try await settled(m)
            XCTAssertEqual(m.problem, SyncProblem(domain: SyncProblem.authDomain, code: 17085).message)
            XCTAssertTrue(m.canTryAgain)
        }
        XCTAssertEqual(SyncTrouble.last(in: saved)?.problem.code, "AUTH-17085", "for Debug settings")
        XCTAssertEqual(m.flow.step, .nameCrew)
        XCTAssertEqual(m.flow.crewName, "Lab Rats")
        XCTAssertEqual(server.name, "Ana")
        XCTAssertEqual(model(nil, server, defaults: saved).flow.crewName, "Lab Rats", "also when the app was closed")

        server.error = nil
        m.name("Lab Rats")
        try await settled(m)
        XCTAssertNil(m.problem)
        XCTAssertFalse(m.canTryAgain)
        XCTAssertEqual(m.flow.crew, labRats)
        XCTAssertEqual(server.calls, Array(repeating: "create Lab Rats", count: 3))
    }

    /// Past the welcome: the answer is lost, I leave the app, the Crew arrives, and `RootView` finds it when I come
    /// back. The joining screen is still open with "Try again".
    func testACrewFoundWhileTheScreenIsOpenIsNotMadeTwice() async throws {
        let fakeData = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey)
        defer { UserDefaults.standard.set(fakeData, forKey: DataFlags.useFakeDataKey) }
        let db = try await FirestoreSelfTest.offlineFirestore()
        for tapsBeforeTheScreenHears in [false, true] {
            let store = CircleStore(defaults: defaults())
            store.displayName = "Ana"
            var made = 0, isThere = false
            let provider = SyncProvider(isFirebaseConfigured: true, store: store, currentUID: { "ana" },
                                        makeSync: { FirebaseSync(groupID: $0, fallbackDisplayName: $1, db: db, store: $2, identity: { "ana" }) },
                                        makeCrew: { name, _, store in
                                            made += 1
                                            store.crewStart = CrewStart(groupID: "crew\(made)", memberID: "ana", groupName: name, inviteCode: "K7M4QX")
                                            throw CircleError.noAnswer
                                        },
                                        hasArrived: { _ in isThere })
            func screen() -> JoinFlowModel {
                JoinFlowModel(.start, actions: CrewActions.of(provider), defaults: defaults(), hasClasses: { false })
            }
            let open = screen()
            open.name("Lab Rats")
            try await settled(open)
            XCTAssertTrue(open.canTryAgain)
            XCTAssertEqual(open.flow.step, .nameCrew)

            isThere = true
            let found = await provider.finishStartedCrew()   // `RootView`, before the screen's own look
            XCTAssertEqual(found?.groupID, "crew1")
            XCTAssertNil(store.crewStart)
            if tapsBeforeTheScreenHears {
                open.name("Lab Rats")
                try await settled(open)
            } else {
                await open.goOn()
            }
            XCTAssertEqual(open.flow.step, .classes)
            XCTAssertEqual(open.flow.crew?.groupID, "crew1")
            XCTAssertFalse(open.canTryAgain)
            XCTAssertEqual(made, 1)
            XCTAssertEqual(provider.crews.groupIDs, ["crew1"])

            // A screen opened after that is for another Crew.
            let next = screen()
            await next.goOn()
            next.pickUpFinished()
            XCTAssertEqual(next.flow.step, .nameCrew)
            next.name("Roomies")
            try await settled(next)
            XCTAssertEqual(made, 2)
        }
    }

    /// The real provider, with a server that takes the Crew but loses every answer. Trying again sends the same one.
    @MainActor
    private final class LostAnswers {
        let store: CircleStore
        let db: Firestore
        var isThere = false
        var made: [String] = []
        var sentNames: [String] = []
        private(set) var provider: SyncProvider!

        init(_ defaults: UserDefaults, db: Firestore) {
            store = CircleStore(defaults: defaults)
            self.db = db
            store.displayName = "Ana"
            provider = SyncProvider(isFirebaseConfigured: true, store: store, currentUID: { "ana" },
                                    makeSync: { FirebaseSync(groupID: $0, fallbackDisplayName: $1, db: db, store: $2, identity: { "ana" }) },
                                    makeCrew: { [unowned self] name, _, store in
                                        if store.crewStart == nil {
                                            made.append(name)
                                            store.crewStart = CrewStart(groupID: "crew\(made.count)", memberID: "ana", groupName: name, inviteCode: "K7M4QX")
                                        }
                                        throw CircleError.noAnswer
                                    },
                                    hasArrived: { [unowned self] _ in isThere },
                                    sendName: { [unowned self] _, name in sentNames.append(name) })
        }

        func screen(_ defaults: UserDefaults) -> JoinFlowModel {
            JoinFlowModel(.start, actions: CrewActions.of(provider), defaults: defaults, hasClasses: { false })
        }
    }

    private func withLostAnswers(_ body: (LostAnswers) async throws -> Void) async throws {
        let fakeData = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey)
        defer { UserDefaults.standard.set(fakeData, forKey: DataFlags.useFakeDataKey) }
        try await body(LostAnswers(defaults(), db: await FirestoreSelfTest.offlineFirestore()))
    }

    private func submit(_ name: String, _ screen: JoinFlowModel) async throws {
        screen.typing(name)
        screen.name(name)
        try await settled(screen)
    }

    /// "Lab Rats" is on its way, then I send "Roomies", then "Lab Rats" turns up.
    func testALateCrewGetsTheNameSentLast() async throws {
        try await withLostAnswers { server in
            let open = server.screen(defaults())
            try await submit("Lab Rats", open)
            try await submit("Roomies", open)
            server.isThere = true
            await server.provider.finishStartedCrew()
            await open.goOn()
            XCTAssertEqual(open.flow.step, .classes)
            XCTAssertEqual(open.flow.crew?.groupID, "crew1")
            XCTAssertEqual(open.flow.crew?.groupName, "Roomies")
            XCTAssertEqual(server.provider.crews.crews.map(\.groupName), ["Roomies"])
            XCTAssertEqual(server.store.crews.crews.map(\.groupName), ["Roomies"])
            XCTAssertEqual(server.sentNames, ["Roomies"])
            XCTAssertEqual(server.made, ["Lab Rats"])
        }
    }

    /// I'm still typing the other name when I come back to the app: it waits for my tap.
    func testANameBeingTypedIsNotDropped() async throws {
        try await withLostAnswers { server in
            let open = server.screen(defaults())
            try await submit("Lab Rats", open)
            open.typing("Roomies")
            server.isThere = true
            await open.goOn()
            open.pickUpFinished()
            XCTAssertEqual(open.flow.step, .nameCrew, "nothing moves under my fingers")
            XCTAssertNil(open.flow.crew)
            try await submit("Roomies", open)
            XCTAssertEqual(open.flow.crew?.groupID, "crew1")
            XCTAssertEqual(open.flow.crew?.groupName, "Roomies")
            XCTAssertEqual(server.sentNames, ["Roomies"])
            XCTAssertEqual(server.made, ["Lab Rats"], "one Crew")
        }
    }

    /// The first screen was closed and another one opened while the Crew was still on its way.
    func testASecondScreensNameCounts() async throws {
        try await withLostAnswers { server in
            try await submit("Lab Rats", server.screen(defaults()))
            let second = server.screen(defaults())
            try await submit("Roomies", second)
            server.isThere = true
            await server.provider.finishStartedCrew()
            second.pickUpFinished()
            XCTAssertEqual(second.flow.step, .classes)
            XCTAssertEqual(second.flow.crew?.groupName, "Roomies")
            XCTAssertEqual(server.provider.crews.crews.map(\.groupName), ["Roomies"])
            XCTAssertEqual(server.made, ["Lab Rats"])
        }
    }

    /// "Lab Rats", then "Roomies", no answer to either, and the screen or the app is closed. "Lab Rats" arrives.
    func testTheNameSentLastCountsAfterClosing() async throws {
        for closesTheApp in [false, true] {
            try await withLostAnswers { server in
                let open = server.screen(defaults())
                try await submit("Lab Rats", open)
                try await submit("Roomies", open)
                let next = closesTheApp ? LostAnswers(server.store.defaults, db: server.db) : server
                next.isThere = true
                let found = await next.provider.finishStartedCrew()
                XCTAssertEqual(found, CrewMembership(groupID: "crew1", groupName: "Roomies", inviteCode: "K7M4QX"))
                XCTAssertEqual(next.provider.finishedCrew, found)
                XCTAssertEqual(next.provider.crews.crews.map(\.groupName), ["Roomies"])
                XCTAssertEqual(next.store.crews.crews.map(\.groupName), ["Roomies"])
                XCTAssertEqual(next.sentNames, ["Roomies"])
                XCTAssertNil(next.store.crewStart)
            }
        }
    }

    /// The first screen was closed. Its Crew is found before or after the next one opens, and I type the same name.
    func testTheSameNameAgainAsksBeforeMakingASecondCrew() async throws {
        for foundBeforeOpening in [false, true] {
            try await withLostAnswers { server in
                try await submit("Lab Rats", server.screen(defaults()))
                server.isThere = true
                if foundBeforeOpening { await server.provider.finishStartedCrew() }
                let next = server.screen(defaults())
                if !foundBeforeOpening { await server.provider.finishStartedCrew() }
                next.pickUpFinished()
                XCTAssertEqual(next.flow.step, .nameCrew)
                try await submit("lab rats", next)
                let twin = try XCTUnwrap(next.twin)
                XCTAssertEqual(twin.groupID, "crew1")
                XCTAssertEqual(next.flow.step, .nameCrew)
                XCTAssertNil(next.problem)
                XCTAssertEqual(server.made, ["Lab Rats"])
                next.open(twin)
                XCTAssertNil(next.twin)
                XCTAssertEqual(next.flow.step, .classes)
                XCTAssertEqual(next.flow.crew?.groupName, "Lab Rats")

                // Really another one: asked once, also when it has to be sent again.
                let another = server.screen(defaults())
                try await submit("Lab Rats", another)
                XCTAssertNotNil(another.twin)
                another.startAnother()
                try await settled(another)
                XCTAssertEqual(server.made, ["Lab Rats", "Lab Rats"])
                XCTAssertTrue(another.canTryAgain)
                try await submit("Lab Rats", another)
                XCTAssertNil(another.twin)
                XCTAssertEqual(server.made.count, 2)
                XCTAssertTrue(server.sentNames.isEmpty)
            }
        }
    }

    /// The found Crew was my tenth: "Roomies" is refused, and "Lab Rats" keeps its name.
    func testARefusedNameDoesNotGoToTheCrewFoundEarlier() async throws {
        try await withLostAnswers { server in
            server.store.crews = CrewList(crews: (1..<CrewList.maxCrews).map {
                CrewMembership(groupID: "old\($0)", groupName: "Old \($0)", inviteCode: "ABCDE\($0)")
            })
            try await submit("Lab Rats", server.screen(defaults()))
            let next = server.screen(defaults())
            server.isThere = true
            await server.provider.finishStartedCrew()
            XCTAssertTrue(server.provider.crews.isFull)
            try await submit("Roomies", next)
            XCTAssertEqual(next.problem, CrewError.limitReached(CrewList.maxCrews).message)
            XCTAssertNil(server.provider.finishedCrew)
            await next.goOn()
            next.pickUpFinished()
            XCTAssertEqual(next.flow.step, .nameCrew)
            XCTAssertEqual(server.provider.crews.crew("crew1")?.groupName, "Lab Rats")
            XCTAssertTrue(server.sentNames.isEmpty)
        }
    }

    /// I'm in "Roomies" already. "Lab Rats" is on its way when I type that name: only an answer to the question
    /// can give it to the Crew that arrives.
    func testANameIsNotSentBeforeTheQuestionIsAnswered() async throws {
        enum Moment: CaseIterable { case cancelled, open, whileTyping }
        for moment in Moment.allCases {
            for startsAnother in [false, true] {
                try await withLostAnswers { server in
                    server.store.crews = CrewList(crews: [roomies()])
                    let screen = server.screen(defaults())
                    try await submit("Lab Rats", screen)
                    if moment == .whileTyping {
                        screen.typing("Roomies")
                    } else {
                        try await submit("Roomies", screen)
                        XCTAssertEqual(screen.twin?.groupID, "room")
                        if moment == .cancelled { screen.forgetTwin() }
                    }
                    server.isThere = true
                    await server.provider.finishStartedCrew()
                    screen.pickUpFinished()
                    await screen.goOn()
                    XCTAssertEqual(screen.flow.step, .nameCrew, "nothing moves: \(moment)")
                    XCTAssertEqual(server.provider.crews.crew("crew1")?.groupName, "Lab Rats")
                    XCTAssertEqual(screen.twin != nil, moment == .open)

                    if moment != .open { try await submit("Roomies", screen) }
                    let twin = try XCTUnwrap(screen.twin, "asked first: \(moment)")
                    XCTAssertEqual(twin.groupID, "room", "not the one that was found")
                    XCTAssertTrue(server.sentNames.isEmpty)
                    if startsAnother {
                        screen.startAnother()
                        try await settled(screen)
                    } else {
                        screen.open(twin)
                    }
                    XCTAssertEqual(screen.flow.step, .classes)
                    XCTAssertEqual(screen.flow.crew?.groupID, startsAnother ? "crew1" : "room")
                    XCTAssertEqual(server.provider.crews.crew("crew1")?.groupName, startsAnother ? "Roomies" : "Lab Rats")
                    XCTAssertEqual(server.sentNames, startsAnother ? ["Roomies"] : [])
                    XCTAssertEqual(server.made, ["Lab Rats"], "never a second one")
                }
            }
        }
    }

    /// The first time, a name is typed that isn't sent yet.
    func testAnotherNameWaitsForMyTap() async throws {
        let server = Server(), m = model(nil, server)
        m.me = "Ana"
        m.choose(.start)
        server.error = CircleError.noAnswer
        m.name("Lab Rats")
        try await settled(m)
        m.typing("Roomies")
        server.finished = labRats
        await m.goOn()
        XCTAssertEqual(m.flow.step, .nameCrew)
        XCTAssertNil(m.flow.crew)
        m.typing("Lab Rats")
        m.me = "Anna"   // mine was changed too
        await m.goOn()
        XCTAssertEqual(m.flow.step, .nameCrew)
        m.me = "Ana"
        await m.goOn()
        XCTAssertEqual(m.flow.step, .classes)
    }

    /// The phone buzzes with each one (`JoinFlowView`).
    func testEveryProblemCounts() async throws {
        let server = Server(), m = model(.code, server)
        m.me = "Ben"
        server.error = CircleError.codeNotFound
        for tries in 1...2 {
            m.find("ZZZZZZ")
            try await settled(m)
            XCTAssertEqual(m.failures, tries, "also the same one again")
        }
        m.say(nil)
        server.error = nil
        m.find("K7M4QX")
        try await settled(m)
        XCTAssertEqual(m.failures, 2)
    }

    func testTryAgainOnlyWhereItCanHelp() async throws {
        let hopeless: [Error] = [CircleError.codeNotFound, CircleError.invalidCode, CrewError.limitReached(10)]
        let hopeful: [Error] = [CircleError.noAnswer, CircleError.couldNotPickCode, URLError(.timedOut)]
        for (errors, helps) in [(hopeless, false), (hopeful, true)] {
            for error in errors {
                let server = Server(), m = model(.start, server)
                m.me = "Ana"
                server.error = error
                m.name("Lab Rats")
                try await settled(m)
                XCTAssertNotNil(m.problem)
                XCTAssertEqual(m.canTryAgain, helps, "\(error)")
            }
        }
    }

    /// The same on the screen for the code, where signing in happens first.
    func testTryingAgainWithACodeKeepsTheCode() async throws {
        let server = Server(), m = model(.code, server)
        m.me = "Ben"
        server.error = NSError(domain: SyncProblem.authDomain, code: 17085)
        m.find("K7M4QX")
        try await settled(m)
        XCTAssertEqual(m.problem, SyncProblem(domain: SyncProblem.authDomain, code: 17085).message)
        XCTAssertEqual(m.flow.step, .code)
        server.error = nil
        m.find("K7M4QX")
        try await settled(m)
        XCTAssertEqual(m.flow.step, .classes)
    }

    func testAWrongCodeStaysOnTheCode() async throws {
        let server = Server(), m = model(.code, server)
        m.find("ZZZZZZ")
        XCTAssertFalse(m.isBusy, "my name first")
        XCTAssertEqual(m.nameRequests, 1)
        m.me = "Ben"
        server.error = CircleError.codeNotFound
        m.find("ZZZZZZ")
        try await settled(m)
        XCTAssertEqual(m.flow.step, .code)
        XCTAssertEqual(m.problem, CircleError.codeNotFound.errorDescription)
        XCTAssertEqual(server.name, "", "nothing sent for a code that leads nowhere")
        server.error = nil
        m.find("K7M4QX")
        try await settled(m)
        XCTAssertNil(m.problem)
        XCTAssertEqual(server.calls, ["join K7M4QX"])
        XCTAssertEqual(server.name, "Ben")
        XCTAssertEqual(m.flow.step, .classes)
        XCTAssertFalse(m.flow.wasIn)
    }

    func testACrewImInAlready() async throws {
        for hasClasses in [false, true] {
            let server = Server()
            server.name = "Ben"
            server.mine = labRats
            let m = model(.code, server, hasClasses: hasClasses)
            XCTAssertFalse(m.asksMyName)
            m.find("K7M4QX")
            try await settled(m)
            XCTAssertEqual(m.flow.step, .youAreIn)
            XCTAssertTrue(m.flow.wasIn)
            XCTAssertTrue(server.calls.isEmpty, "nothing to join")
            m.goOnFromMyCrew()
            XCTAssertEqual(m.flow.step, hasClasses ? .finished : .classes)
        }
    }

    func testSomeoneKnownGoesStraightIn() async throws {
        let server = Server()
        server.name = "Ana"
        let first = model(nil, server)
        XCTAssertFalse(first.asksMyName)
        first.choose(.start)
        XCTAssertEqual(first.flow.step, .nameCrew)
        let inside = model(.start, server, hasClasses: true)
        inside.name("Lab Rats")
        try await settled(inside)
        XCTAssertEqual(inside.flow.step, .finished, "not asked about classes again")
    }

    /// Back from page 2: the same again goes on, another name is for the Crew that is there.
    func testBackFromPageTwoNeverMakesASecondCrew() async throws {
        let server = Server(), m = model(nil, server)
        m.me = "Ana"
        m.choose(.start)
        m.name("Lab Rats")
        try await settled(m)
        m.back()
        XCTAssertEqual(m.flow.step, .nameCrew)
        server.finished = labRats
        await m.goOn()
        m.pickUpFinished()
        XCTAssertEqual(m.flow.step, .nameCrew, "it's in already: nothing moves by itself")
        m.name("Lab Rats")
        XCTAssertFalse(m.isBusy)
        XCTAssertEqual(m.flow.step, .classes)
        m.back()
        m.name("Roomies")
        try await settled(m)
        XCTAssertEqual(m.flow.step, .classes)
        XCTAssertEqual(server.calls, ["create Lab Rats"])
        XCTAssertEqual(server.renames, ["Roomies"])
    }

    func testBackFromPageTwoWithTheSameCode() async throws {
        let server = Server(), m = model(nil, server)
        m.me = "Ben"
        m.choose(.code)
        m.find("K7M4QX")
        try await settled(m)
        m.back()
        server.mine = labRats
        m.find("K7M4QX")
        XCTAssertEqual(m.flow.step, .classes, "no \"You're already in\" a moment after joining")
        XCTAssertEqual(server.calls, ["join K7M4QX"])
    }

    /// Back from page 2 to correct my own name, with the same Crew.
    func testMyNameCorrectedAfterGoingBackIsSaved() async throws {
        for way in [JoinFlow.Way.start, .code] {
            let server = Server(), m = model(nil, server)
            func goOn() { way == .start ? m.name("Lab Rats") : m.find("K7M4QX") }
            m.me = "An"
            m.choose(way)
            goOn()
            try await settled(m)
            XCTAssertEqual(server.name, "An")
            m.back()
            m.me = "Ana"
            server.saveError = CircleError.noAnswer
            goOn()
            try await settled(m)
            XCTAssertNotNil(m.problem, "not saved is said, where it can be tried again")
            XCTAssertNotEqual(m.flow.step, .classes)
            server.saveError = nil
            goOn()
            try await settled(m)
            XCTAssertEqual(server.name, "Ana")
            XCTAssertEqual(m.flow.step, .classes)
            XCTAssertEqual(server.calls.count, 1, "no second Crew, and not joined twice")
            XCTAssertTrue(server.renames.isEmpty)
        }
    }

    func testMyNameIsSavedWithTheCodeOfACrewImIn() async throws {
        let server = Server(), m = model(nil, server)
        server.mine = labRats
        m.me = "Ana"
        m.choose(.code)
        m.find("K7M4QX")
        try await settled(m)
        XCTAssertEqual(m.flow.step, .youAreIn)
        XCTAssertEqual(server.name, "Ana")
        XCTAssertTrue(server.calls.isEmpty)
    }

    /// Updated on the old "seats", where the invite may have been sent.
    func testACrewFromTheOldScreensKeepsItsName() async throws {
        let old = #"{"isFirstTime":true,"step":"seats","way":"start","crew":{"groupID":"lab","groupName":"Lab Rats","inviteCode":"K7M4QX"},"crewName":"Lab Rats","inviteCode":"","wasIn":false,"isInviteSent":true}"#
        let server = Server(), saved = defaults()
        server.name = "Ana"
        saved.set(Data(old.utf8), forKey: JoinFlowModel.progressKey)
        let m = model(nil, server, crews: CrewList(crews: [labRats]), defaults: saved)
        XCTAssertEqual(m.flow.step, .classes)
        m.back()
        m.name("Lab Rats")
        XCTAssertEqual(m.flow.step, .classes)
        XCTAssertTrue(server.calls.isEmpty, "no second one with that name")
        m.back()
        m.name("Roomies")
        try await settled(m)
        XCTAssertEqual(server.calls, ["create Roomies"])
        XCTAssertTrue(server.renames.isEmpty)
    }

    /// The Crew made here isn't renamed to the name of another one of mine without asking.
    func testRenamingAsksAboutACrewWithThatName() async throws {
        let server = Server(), m = model(nil, server)
        m.me = "Ana"
        m.choose(.start)
        m.name("Lab Rats")
        try await settled(m)
        m.back()
        server.twin = CrewMembership(groupID: "room", groupName: "Roomies", inviteCode: "R4T9WZ")
        m.name("Roomies")
        try await settled(m)
        XCTAssertEqual(m.twin?.groupID, "room")
        XCTAssertTrue(server.renames.isEmpty)
        m.startAnother()
        try await settled(m)
        XCTAssertEqual(server.renames, ["Roomies"])
        XCTAssertEqual(server.calls, ["create Lab Rats"])
        XCTAssertEqual(m.flow.step, .classes)
    }

    func testClosingTheAppHalfway() async throws {
        let server = Server(), saved = defaults()
        let before = model(nil, server, defaults: saved)
        before.me = "Ana"
        before.choose(.start)
        server.error = CircleError.noAnswer
        before.name("Lab Rats")
        try await settled(before)
        // The answer never came, and the app was closed. Now the Crew turns out to be there.
        let after = model(nil, server, defaults: saved)
        XCTAssertEqual(after.flow.step, .nameCrew)
        await after.goOn()
        XCTAssertEqual(after.flow.step, .nameCrew)
        server.finished = labRats
        await after.goOn()
        XCTAssertEqual(after.flow.step, .classes)
        let crews = CrewList(crews: [labRats])
        XCTAssertEqual(model(nil, server, crews: crews, defaults: saved).flow.step, .classes)
        XCTAssertEqual(model(nil, server, crews: crews, defaults: saved, hasClasses: true).flow.step, .finished)
        let again = model(nil, server, crews: crews, defaults: saved)
        again.finish()
        XCTAssertNil(saved.object(forKey: JoinFlowModel.progressKey))
    }

    func testMyNameIsThereAgainAfterClosing() {
        let server = Server(), saved = defaults()
        let before = model(nil, server, defaults: saved)
        before.me = "Ana"
        before.choose(.code)
        let after = model(nil, server, defaults: saved)
        XCTAssertEqual(after.me, "Ana")
        XCTAssertTrue(after.asksMyName, "nobody has it yet, so it can still be changed")
        XCTAssertEqual(after.flow.step, .code)
    }

    func testPageTwoStaysUntilThereIsAClass() {
        var has = false
        let server = Server()
        server.name = "Ana"
        server.mine = labRats
        let suite = defaults()
        var flow = JoinFlow()
        _ = flow.choose(.start, me: "Ana")
        flow.entered(labRats, hasClasses: false)
        suite.set(try? JSONEncoder().encode(flow), forKey: JoinFlowModel.progressKey)
        let m = JoinFlowModel(nil, crews: CrewList(crews: [labRats]), actions: server.actions(labRats), defaults: suite,
                              hasClasses: { has })
        m.timetableClosed()
        XCTAssertEqual(m.flow.step, .classes)
        has = true
        m.timetableClosed()
        XCTAssertEqual(m.flow.step, .finished)
    }

    // MARK: The question about alerts

    func testAlertsAreAskedAboutOnce() async {
        let saved = defaults()
        let question = AlertsQuestion(defaults: saved, canAsk: { true })
        question.look(ScreenTurn())
        XCTAssertEqual(question.turn.state, .idle, "no photo yet")
        await question.photoSent()
        question.look(ScreenTurn(camera: true))
        XCTAssertEqual(question.turn.state, .waiting)
        question.look(ScreenTurn())
        XCTAssertEqual(question.turn.state, .up)
        question.cameUp()
        question.standAside()   // the camera
        question.answered()     // SwiftUI says the sheet is gone
        XCTAssertFalse(saved.bool(forKey: AlertsQuestion.askedKey), "not an answer")
        question.look(ScreenTurn())
        question.cameUp()
        question.answered()
        XCTAssertTrue(saved.bool(forKey: AlertsQuestion.askedKey))
        await question.photoSent()
        XCTAssertEqual(question.turn.state, .idle)
        let afterARestart = AlertsQuestion(defaults: saved, canAsk: { true })
        await afterARestart.photoSent()
        XCTAssertEqual(afterARestart.turn.state, .idle)
    }

    func testSomebodyWhoAnsweredIOSIsNeverAsked() async {
        let question = AlertsQuestion(defaults: defaults(), canAsk: { false })
        await question.photoSent()
        XCTAssertEqual(question.turn.state, .idle)
    }

    func testTheAppOpensOnTheRightScreen() {
        XCTAssertEqual(FirstScreen.decide(setupDone: true, wasOnScreen: false), .tabs)
        XCTAssertEqual(FirstScreen.decide(setupDone: true, wasOnScreen: true), .tabs)
        XCTAssertEqual(FirstScreen.decide(setupDone: false, wasOnScreen: false), .nothingYet, "perhaps it can't be read yet")
        XCTAssertEqual(FirstScreen.decide(setupDone: false, wasOnScreen: true), .welcome)
    }

    // MARK: The saved list of Crews

    private func save(_ crews: [CrewMembership], in store: CircleStore) { store.crews = CrewList(crews: crews) }

    private func roomies() -> CrewMembership { CrewMembership(groupID: "room", groupName: "Roomies", inviteCode: "ABCDEF") }

    /// `joined` turns fake data off.
    private func keepingFakeData(_ body: () throws -> Void) rethrows {
        let before = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey)
        defer {
            UserDefaults.standard.set(before, forKey: DataFlags.useFakeDataKey)
            AppDataModel.shared.reload()
        }
        try body()
    }

    /// The app started before the phone was first unlocked: the list seemed empty.
    func testAListThatCouldNotBeReadIsNotSavedOver() throws {
        let store = CircleStore(defaults: defaults())
        let provider = SyncProvider(isFirebaseConfigured: false, store: store)
        XCTAssertTrue(provider.crews.crews.isEmpty)
        save([labRats], in: store)   // it was there all along
        store.displayName = "Ana"
        try keepingFakeData { try provider.joined(roomies()) }
        XCTAssertEqual(provider.crews.groupIDs, ["lab", "room"])
        XCTAssertEqual(store.crews.groupIDs, ["lab", "room"])
        XCTAssertEqual(provider.displayName, "Ana")
    }

    func testTheListIsReadAgain() {
        let store = CircleStore(defaults: defaults())
        let provider = SyncProvider(isFirebaseConfigured: false, store: store)
        XCTAssertFalse(provider.readSavedAgain())
        save([labRats], in: store)
        XCTAssertTrue(provider.readSavedAgain())
        XCTAssertEqual(provider.membership, labRats)
        XCTAssertFalse(provider.readSavedAgain(), "only once")
    }

    func testCrewsFoundInTheBackgroundAreStillNewsOnScreen() {
        let store = CircleStore(defaults: defaults())
        let provider = SyncProvider(isFirebaseConfigured: false, store: store)
        save([labRats], in: store)
        XCTAssertTrue(provider.readSavedAgain(startsListening: false))
        XCTAssertEqual(provider.membership, labRats)
        XCTAssertFalse(provider.readSavedAgain(startsListening: false))
        XCTAssertTrue(provider.readSavedAgain(), "or Home would stay without a Crew")
        XCTAssertFalse(provider.readSavedAgain(), "only once")
    }

    func testADamagedListIsKeptBeforeItIsReplaced() throws {
        let saved = defaults(), damaged = Data("{\"crews\":[{".utf8)
        saved.set(damaged, forKey: CircleStore.crewsKey)
        let store = CircleStore(defaults: saved)
        let provider = SyncProvider(isFirebaseConfigured: false, store: store)
        try keepingFakeData { try provider.joined(labRats) }
        XCTAssertEqual(store.crews.groupIDs, ["lab"])
        XCTAssertEqual(saved.array(forKey: CircleStore.crewsKey + ".unreadable") as? [Data], [damaged])
    }

    func testACrewBeingMadeIsRemembered() {
        let store = CircleStore(defaults: defaults())
        XCTAssertNil(store.crewStart)
        let start = CrewStart(groupID: "lab", memberID: "ana", groupName: "Lab Rats", inviteCode: "K7M4QX")
        store.crewStart = start
        XCTAssertEqual(store.crewStart, start)
        store.crewStart = nil
        XCTAssertNil(store.crewStart)
    }

    // MARK: For the pictures (`ScreenRenderTests`)

    /// After Firebase said no.
    static func setupOff() async throws -> JoinFlowModel {
        let suite = UserDefaults(suiteName: "ct-join-setup-off")!
        suite.removePersistentDomain(forName: "ct-join-setup-off")
        let server = Server()
        server.error = NSError(domain: SyncProblem.authDomain, code: 17085)
        let m = JoinFlowModel(.start, actions: server.actions(CrewMembership(groupID: "lab", groupName: "Lab Rats", inviteCode: "K7M4QX")),
                              defaults: suite, hasClasses: { false })
        m.me = "Ana"
        m.name("Lab Rats")
        for _ in 0..<500 where m.isBusy { try await Task.sleep(for: .milliseconds(10)) }
        return m
    }

    static func everyScreen() async throws -> [JoinFlowModel] {
        let crew = CrewMembership(groupID: "lab", groupName: "Lab Rats", inviteCode: "K7M4QX")
        let steps: [JoinFlow.Step] = [.welcome, .nameCrew, .code, .classes]
        let pages = steps.map { step -> JoinFlowModel in
            let suite = UserDefaults(suiteName: "ct-join-pictures")!
            suite.removePersistentDomain(forName: "ct-join-pictures")
            var flow = JoinFlow()
            switch step {
            case .nameCrew: _ = flow.choose(.start, me: "Ana")
            case .code: _ = flow.choose(.code, me: "Ana")
            case .classes:
                _ = flow.choose(.start, me: "Ana")
                flow.entered(crew, hasClasses: false)
            default: break
            }
            suite.set(try? JSONEncoder().encode(flow), forKey: JoinFlowModel.progressKey)
            return JoinFlowModel(nil, crews: CrewList(crews: [crew]), actions: Server().actions(crew), defaults: suite,
                                 hasClasses: { false })
        }
        // Opening the app again skips "You're already in", so this one types its code.
        let server = Server()
        server.name = "Ana"
        server.mine = crew
        let mine = JoinFlowModel(.code, actions: server.actions(crew), hasClasses: { false })
        mine.find(crew.inviteCode)
        for _ in 0..<500 where mine.isBusy { try await Task.sleep(for: .milliseconds(10)) }
        return pages + [mine]
    }
}
