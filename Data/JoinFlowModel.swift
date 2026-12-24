import Foundation
import Observation
import UIKit
import UserNotifications
import ClassDomain
import ClassSync

/// The joining screens' state: which one is up (`JoinFlow` decides), and what the server said.
@MainActor
@Observable
final class JoinFlowModel {
    /// Where the first time got to, so closing the app halfway goes on there.
    static let progressKey = "welcome.progress"

    private(set) var flow: JoinFlow
    /// Something is on its way to the server: the buttons wait.
    private(set) var isBusy = false
    /// What went wrong, in words, on the screen where it can be fixed.
    private(set) var problem: String?
    /// The server was asked and it didn't work out: the same can be sent again. Until another screen is up.
    private(set) var canTryAgain = false
    /// My picture as taken just now, sharper than the small one that is saved.
    private(set) var largePicture: UIImage?
    /// Goes up with every new picture: the dot drops in again.
    private(set) var pictures = 0

    let actions: CrewActions
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let hasClassesNow: @MainActor () -> Bool
    @ObservationIgnored private let canAskForReminders: @MainActor () async -> Bool
    @ObservationIgnored private let picture: @MainActor () -> Data?

    /// `way`: from inside the app; nil the first time.
    init(_ way: JoinFlow.Way?, crews: CrewList? = nil, actions: CrewActions? = nil, defaults: UserDefaults = .standard,
         picture: @escaping @MainActor () -> Data? = { ProfilePictureStore.shared.data },
         hasClasses: @escaping @MainActor () -> Bool = { Reminders.hasClasses() },
         canAskForReminders: @escaping @MainActor () async -> Bool = { await Reminders.canAsk() }) {
        self.actions = actions ?? CrewActions.make()
        self.defaults = defaults
        self.picture = picture
        self.hasClassesNow = hasClasses
        self.canAskForReminders = canAskForReminders
        if let way {
            flow = JoinFlow(way)
        } else {
            let saved = SavedJSON.read(JoinFlow.self, key: Self.progressKey, from: defaults)
            flow = JoinFlow.resuming(saved, crews: crews ?? SyncProvider.shared.crews)
        }
    }

    var hasClasses: Bool { hasClassesNow() }
    var hasPicture: Bool { picture() != nil }
    /// Then the picture and name screen is skipped.
    private var knowsMe: Bool { hasPicture && CircleNames.displayName(actions.myName()) != nil }

    /// The first time, after the app was closed halfway: perhaps my Crew got there after all.
    func goOn() async {
        guard flow.isFirstTime, flow.crew == nil, flow.way == .start, !isBusy,
              let crew = await actions.finishStarted(), flow.crew == nil, flow.way == .start else { return }
        change { $0.entered(crew) }
    }

    // MARK: Buttons

    func choose(_ way: JoinFlow.Way) { change { $0.choose(way) } }

    func back() {
        guard !isBusy else { return }
        change { $0.back() }
    }

    func name(_ raw: String) {
        switch change({ $0.name(raw, knowsMe: knowsMe) }) {
        case .invalid:
            problem = Self.isEmpty(raw) ? "Give your crew a name first." : "Crew names have up to \(CircleNames.maxGroupName) characters."
        case .moved: break
        case .enter: send { try await self.enter() }
        }
    }

    func find(_ code: String) {
        send {
            if let mine = try await self.actions.find(code) {
                self.change { $0.entered(mine, wasIn: true) }
            } else if self.change({ $0.found(code, knowsMe: self.knowsMe) }) == .enter {
                try await self.enter()
            }
        }
    }

    func sitDown(as name: String) {
        guard flow.sitDown(as: name) == .enter else {
            problem = Self.isEmpty(name) ? "Type your name first." : "Names have up to \(CircleNames.maxDisplayName) characters."
            return
        }
        send {
            if CircleNames.displayName(name) != self.actions.myName() { try await self.actions.saveName(name) }
            try await self.enter()
        }
    }

    func use(_ image: UIImage?) {
        guard let image, let jpeg = ProfilePicture.make(from: image) else {
            problem = "That picture couldn’t be used. Try another one."
            return
        }
        problem = nil
        largePicture = ProfilePicture.large(from: image)
        SocialModel.shared.setProfilePicture(jpeg)
        pictures += 1
    }

    func say(_ words: String?) { problem = words }

    func inviteSent() { change { $0.inviteSent() } }

    /// The timetable screens closed; or "Done", when my classes are in already.
    func timetableClosed() async {
        let ask = await canAskForReminders()
        change { $0.afterTimetable(hasClasses: hasClasses, canAskForReminders: ask) }
    }

    func finish() { change { $0.finish() } }

    // MARK: Inside

    private func enter() async throws {
        if flow.way == .code {
            let crew = try await actions.join(flow.inviteCode)
            change { $0.entered(crew) }
        } else {
            let crew = try await actions.create(flow.crewName)
            change { $0.entered(crew) }
        }
    }

    private func send(_ work: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        problem = nil
        canTryAgain = false
        isBusy = true
        Task {
            do {
                try await work()
            } catch {
                problem = SyncTrouble.message(for: error, what: flow.way == .code ? "join" : "create", defaults: defaults)
                canTryAgain = true
                TrackingLog.write("circle.error", ["err": "\(error)"])
            }
            isBusy = false
        }
    }

    @discardableResult
    private func change<T>(_ edit: (inout JoinFlow) -> T) -> T {
        var next = flow
        let answer = edit(&next)
        if next.step != flow.step {
            problem = nil
            canTryAgain = false
        }
        flow = next
        save()
        return answer
    }

    private func save() {
        guard flow.isFirstTime else { return }
        if flow.step == .finished {
            defaults.removeObject(forKey: Self.progressKey)
        } else if let data = try? JSONEncoder().encode(flow) {
            defaults.set(data, forKey: Self.progressKey)
        }
    }

    private static func isEmpty(_ raw: String) -> Bool { raw.allSatisfy(\.isWhitespace) }
}

/// The iPhone's question about notifications.
enum Reminders {
    /// A class that still meets is in the timetable. Read from the tracker, which gets every change.
    @MainActor
    static func hasClasses(now: Date = .now) -> Bool {
        let today = Calendar.current.startOfDay(for: now)
        return TrackingEngine.shared.schedule.meetings.contains { !$0.isTest && $0.termEnd >= today }
    }

    /// Nobody answered it yet. iOS asks only once.
    static func canAsk() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined
    }

    static func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }
}
