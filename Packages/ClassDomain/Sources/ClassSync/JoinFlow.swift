import Foundation
import ClassDomain

/// What comes next on the way into a Crew. The first start has two pages:
///
/// 1. Who I am and which Crew: my first name, then a code or a new Crew's name, opened in place.
/// 2. When my classes are. Skipped by somebody who has classes in already.
///
/// From inside the app it starts with the code or the new Crew's name. Nothing here asks an iPhone question,
/// for a picture or for friends: the first photo, Settings and Home do that.
///
/// Saved between launches the first time, so closing the app halfway goes on where it was.
public struct JoinFlow: Codable, Hashable, Sendable {
    public enum Way: String, Codable, Sendable { case start, code }

    public enum Step: String, Codable, Sendable {
        /// Page 1: my name and the two ways in.
        case welcome
        /// Page 1 with a field for the new Crew's name.
        case nameCrew
        /// Page 1 with the six places for the code.
        case code
        /// The code was of a Crew I'm in already.
        case youAreIn
        /// Page 2.
        case classes
        case finished
        /// Screens of older versions. Only ever read from what such a version saved; `resuming` moves on.
        case you, seats, reminders
    }

    /// What tapping a page's main button leads to.
    public enum Answer: Hashable, Sendable {
        /// What was typed can't be used: stay.
        case invalid
        /// Something else is up.
        case moved
        /// Everything is known: create or join the Crew now, then call `entered`.
        case enter
    }

    public let isFirstTime: Bool
    public private(set) var step: Step
    public private(set) var way: Way?
    /// My name as typed on page 1, until the Crew has it. Nil: not typed yet, or saved by an older version.
    public private(set) var myName: String?
    /// As it will be saved.
    public private(set) var crewName = ""
    public private(set) var inviteCode = ""
    /// The Crew I started or joined.
    public private(set) var crew: CrewMembership?
    /// I was in it before: I typed its code, or chose it over a second Crew with the same name.
    public private(set) var wasIn = false
    /// The Crew was made in these screens, where nobody can have been invited yet. Nil: saved by an older version,
    /// whose seats had the invite on them.
    public private(set) var isMadeHere: Bool?

    /// The first time, from the welcome.
    public init() {
        isFirstTime = true
        step = .welcome
    }

    /// From inside the app, without the welcome.
    public init(_ way: Way) {
        isFirstTime = false
        self.way = way
        step = Self.firstStep(way)
    }

    /// Where to go on after the app was closed or updated. A Crew I'm no longer in, or nothing saved: from the
    /// start. A screen that no longer exists: the page that has its question now, keeping what was typed and the
    /// Crew.
    public static func resuming(_ saved: JoinFlow?, crews: CrewList, hasClasses: Bool) -> JoinFlow {
        guard var flow = saved, flow.isFirstTime else { return JoinFlow() }
        if let crew = flow.crew, crews.crew(crew.groupID) == nil { return JoinFlow() }
        switch flow.step {
        case .welcome, .nameCrew, .code, .finished: break
        case .you: flow.step = flow.way.map(firstStep) ?? .welcome
        case .seats, .youAreIn, .classes: flow.step = flow.crew == nil ? .welcome : nextStep(hasClasses)
        case .reminders: flow.step = .finished
        }
        return flow
    }

    /// A way in was tapped on page 1. My name comes first.
    public mutating func choose(_ way: Way, me: String) -> Answer {
        guard step == .welcome, let me = CircleNames.displayName(me) else { return .invalid }
        // Another way in is another Crew than the one this page led to before.
        if way != self.way { leaveCrew() }
        myName = me
        self.way = way
        step = Self.firstStep(way)
        return .moved
    }

    /// From inside the app the first page closes instead.
    public var canGoBack: Bool {
        switch step {
        case .nameCrew, .code: return isFirstTime
        case .classes: return way != nil
        case .welcome, .youAreIn, .finished, .you, .seats, .reminders: return false
        }
    }

    /// Going back from page 2 keeps the Crew: `name` and `isIn` know it again.
    public mutating func back() {
        guard canGoBack else { return }
        step = step == .classes ? way.map(Self.firstStep) ?? .welcome : .welcome
    }

    /// The new Crew's name. The same name again, after going back: on with the Crew that has it.
    public mutating func name(_ raw: String, me: String, hasClasses: Bool) -> Answer {
        guard step == .nameCrew, let me = CircleNames.displayName(me), let name = CircleNames.groupName(raw) else {
            return .invalid
        }
        myName = me
        crewName = name
        if let crew, crew.groupName == name {
            step = Self.nextStep(hasClasses)
            return .moved
        }
        // Another name for one that keeps its own: that's another Crew.
        if isMadeHere != true { leaveCrew() }
        return .enter
    }

    /// The Crew made here gets the name typed after going back, instead of a second Crew being made. One from an
    /// older version's screens keeps its name: the invite may be out already.
    public var crewToRename: CrewMembership? {
        guard step == .nameCrew, way == .start, isMadeHere == true, let crew, crew.groupName != crewName else { return nil }
        return crew
    }

    /// The same code again, after going back: on with the Crew it led to. False: ask the server.
    public mutating func isIn(_ raw: String, hasClasses: Bool) -> Bool {
        guard step == .code, let crew, let code = InviteCode.normalize(raw),
              InviteCode.normalize(crew.inviteCode) == code else { return false }
        step = Self.nextStep(hasClasses)
        return true
    }

    /// The code leads to a Crew I'm not in.
    public mutating func found(_ raw: String, me: String) -> Answer {
        guard step == .code, let me = CircleNames.displayName(me), let code = InviteCode.normalize(raw) else {
            return .invalid
        }
        myName = me
        inviteCode = code
        return .enter
    }

    /// The Crew has me. Typing the code of one I'm in already is said first; nothing else is on the way to my
    /// classes.
    public mutating func entered(_ crew: CrewMembership, wasIn: Bool = false, hasClasses: Bool) {
        self.crew = crew
        self.wasIn = wasIn
        isMadeHere = way == .start && !wasIn
        step = wasIn && way == .code ? .youAreIn : Self.nextStep(hasClasses)
    }

    /// On from "You're already in".
    public mutating func goOn(hasClasses: Bool) {
        guard step == .youAreIn else { return }
        step = Self.nextStep(hasClasses)
    }

    /// The import or the class editor closed. Without a class page 2 stays, with "Do this later" on it.
    public mutating func afterTimetable(hasClasses: Bool) {
        guard step == .classes, hasClasses else { return }
        step = .finished
    }

    public mutating func finish() { step = .finished }

    private mutating func leaveCrew() {
        crew = nil
        wasIn = false
        isMadeHere = nil
    }

    private static func firstStep(_ way: Way) -> Step { way == .start ? .nameCrew : .code }
    private static func nextStep(_ hasClasses: Bool) -> Step { hasClasses ? .finished : .classes }
}

/// A Crew being made. Saved on the phone before it's sent, so trying again after no answer (offline, or the
/// app was closed) sends the same Crew again instead of a second one.
public struct CrewStart: Codable, Hashable, Sendable {
    public let groupID: String
    /// Who started it.
    public let memberID: String
    /// The name it was sent with.
    public var groupName: String
    public var inviteCode: String
    /// Another name typed after it was sent. The Crew gets it once it's there. Nil: none (also when saved by
    /// an older version).
    public private(set) var wantedName: String?

    public init(groupID: String, memberID: String, groupName: String, inviteCode: String) {
        self.groupID = groupID
        self.memberID = memberID
        self.groupName = groupName
        self.inviteCode = inviteCode
    }

    /// `name` was typed last.
    public mutating func want(_ name: String) { wantedName = name == groupName ? nil : name }

    /// It's sent (again), under the name typed last.
    public mutating func send(as name: String) {
        groupName = name
        wantedName = nil
    }

    public enum State: Hashable, Sendable {
        /// The server has it.
        case arrived
        /// It waits in the phone's queue.
        case onItsWay
        /// Never sent, or refused: send it again.
        case nowhere
        /// Another Crew got the code first: send it again with a new one.
        case codeTaken
    }

    /// - Parameters:
    ///   - codeLeadsTo: the Crew the server says this code is for.
    ///   - isWaiting: that answer has a write in it that the server hasn't seen yet.
    public func state(codeLeadsTo: String?, isWaiting: Bool) -> State {
        guard let codeLeadsTo else { return .nowhere }
        guard codeLeadsTo == groupID else { return .codeTaken }
        return isWaiting ? .onItsWay : .arrived
    }

    /// As it was sent.
    public var membership: CrewMembership {
        CrewMembership(groupID: groupID, groupName: groupName, inviteCode: inviteCode)
    }
}
