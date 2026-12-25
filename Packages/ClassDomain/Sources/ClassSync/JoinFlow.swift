import Foundation
import ClassDomain

/// Which screen comes next on the way into a Crew (docs/design/README.md, "Welcome, invite and join"):
///
/// - Starting one: welcome → name it → your picture and name → save some seats → timetable.
/// - By code: welcome → the code → your picture and name → you're in → timetable.
///
/// From inside the app the same steps come without the welcome. Somebody who has a name and a picture skips
/// that step. Notifications are asked for after the timetable, and only once there is a class in it.
///
/// Saved between launches the first time, so closing the app halfway goes on where it was.
public struct JoinFlow: Codable, Hashable, Sendable {
    public enum Way: String, Codable, Sendable { case start, code }

    public enum Step: String, Codable, Sendable {
        case welcome, nameCrew, code, you, seats, youAreIn, reminders, finished
    }

    /// What tapping a step's main button leads to.
    public enum Answer: Hashable, Sendable {
        /// What was typed can't be used: stay.
        case invalid
        /// Another screen is up.
        case moved
        /// Everything is known: create or join the Crew now, then call `entered`.
        case enter
    }

    public let isFirstTime: Bool
    public private(set) var step: Step
    public private(set) var way: Way?
    /// As it will be saved.
    public private(set) var crewName = ""
    public private(set) var inviteCode = ""
    /// The Crew I started or joined.
    public private(set) var crew: CrewMembership?
    /// I typed the code of a Crew I was in already.
    public private(set) var wasIn = false
    public private(set) var isInviteSent = false

    /// The first time, from the welcome.
    public init() {
        isFirstTime = true
        step = .welcome
    }

    /// From inside the app, without the welcome.
    public init(_ way: Way) {
        isFirstTime = false
        self.way = way
        step = way == .start ? .nameCrew : .code
    }

    /// Where to go on after the app was closed. A Crew I'm no longer in, or nothing saved: from the start.
    public static func resuming(_ saved: JoinFlow?, crews: CrewList) -> JoinFlow {
        guard let saved, saved.isFirstTime else { return JoinFlow() }
        if let crew = saved.crew, crews.crew(crew.groupID) == nil { return JoinFlow() }
        return saved
    }

    public mutating func choose(_ way: Way) {
        guard step == .welcome else { return }
        self.way = way
        step = way == .start ? .nameCrew : .code
    }

    /// Only before I'm in a Crew. From inside the app the first screen closes instead.
    public var canGoBack: Bool {
        switch step {
        case .nameCrew, .code: return isFirstTime
        case .you: return true
        case .welcome, .seats, .youAreIn, .reminders, .finished: return false
        }
    }

    public mutating func back() {
        guard canGoBack else { return }
        step = step == .you ? (way == .code ? .code : .nameCrew) : .welcome
    }

    /// - Parameter knowsMe: I have a name and a picture.
    public mutating func name(_ raw: String, knowsMe: Bool) -> Answer {
        guard step == .nameCrew, let name = CircleNames.groupName(raw) else { return .invalid }
        crewName = name
        return meNext(knowsMe)
    }

    /// The code leads to a Crew.
    public mutating func found(_ raw: String, knowsMe: Bool) -> Answer {
        guard step == .code, let code = InviteCode.normalize(raw) else { return .invalid }
        inviteCode = code
        return meNext(knowsMe)
    }

    private mutating func meNext(_ knowsMe: Bool) -> Answer {
        if knowsMe { return .enter }
        step = .you
        return .moved
    }

    /// My name is needed; the picture isn't.
    public func sitDown(as name: String) -> Answer {
        step == .you && CircleNames.displayName(name) != nil ? .enter : .invalid
    }

    /// The Crew has me.
    public mutating func entered(_ crew: CrewMembership, wasIn: Bool = false) {
        self.crew = crew
        self.wasIn = wasIn
        step = way == .start ? .seats : .youAreIn
    }

    public mutating func inviteSent() { isInviteSent = true }

    /// The timetable screens closed, with or without a class.
    public mutating func afterTimetable(hasClasses: Bool, canAskForReminders: Bool) {
        step = hasClasses && canAskForReminders ? .reminders : .finished
    }

    public mutating func finish() { step = .finished }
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

/// The seats on "Save some seats".
public enum Seats {
    /// The grid's 4 rows of 5.
    public static let shown = 20

    /// Who sits where: me first, then the others in the order they came up, so nobody changes seats when
    /// somebody joins. `before`: the seats until now.
    public static func arrange(_ before: [String], members: [String], me: String?) -> [String] {
        let stay = before.filter { members.contains($0) && $0 != me }
        let new = members.filter { !stay.contains($0) && $0 != me }
        return members.filter { $0 == me } + stay + new
    }
}
