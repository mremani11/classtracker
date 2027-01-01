#if DEBUG
import Foundation
import UIKit
import FirebaseAuth
import FirebaseFirestore
import ClassDomain
import ClassSync

/// End-to-end test mode, for the two-simulator scenario in CI (`.github/workflows/e2e.yml`,
/// `Tests/ClassTrackerUITests`). Everything here is inert unless the app is launched with
/// `-uitest`, and the whole file is compiled out of Release, so the shipped app is unchanged.
///
/// In test mode:
/// - Firebase Auth and Firestore talk to the Local Emulator Suite on this Mac (127.0.0.1), never a
///   real project (`FirebaseBootstrap` calls `pointFirebaseAtEmulators`).
/// - The camera is a stand-in (`CameraSources.make`): a teal "room" and a pink "selfie" instead of a
///   capture session (simulators have no camera), and no permission question. The tests look for those
///   two colours on the screen, to know the pictures really are there.
/// - "Take a photo" on the page "Name and picture" takes a green stand-in at once.
/// - `-uitest-crews` puts a made-up server behind the joining screens, for their pictures (that build has no
///   Firebase): every code leads to Lab Rats, except ZZZZZZ, and two friends join a Crew just started.
/// - `-uitest-crew-page` puts two made-up Crews on Settings → More → Your Crews (`CircleView.madeUp`), and
///   `-uitest-removed` says that I was taken out of one. Both only for their pictures.
/// - Test classes count (`DataFlags.countTestClasses`; off by default in the app) and go to the Crew
///   (`DataFlags.sendsTestClasses`; only possible here).
/// - `-uitest-class-in-progress` adds a test class that is on right now (`applyLaunchState`).
/// Notification and location prompts are never triggered by the scenario (it adds no classes to the timetable,
/// and Location stays off), so no system alert interrupts the tests.
enum UITestHooks {
    static let launchArgument = "-uitest"
    static let classInProgressArgument = "-uitest-class-in-progress"
    static let madeUpCrewsArgument = "-uitest-crews"
    static let crewPageArgument = "-uitest-crew-page"
    static let removedArgument = "-uitest-removed"
    /// The class the scenario photographs.
    static let className = "E2E Lab"

    static let isActive = ProcessInfo.processInfo.arguments.contains(launchArgument)

    /// Auth on 9099 and Firestore on 8080 (`firebase/firebase.json`). Called with the Firestore
    /// settings just before they are applied (before any read or write), so the cache settings
    /// (offline persistence) stay as they are and only the host changes.
    static func pointFirebaseAtEmulators(_ settings: FirestoreSettings) {
        guard isActive else { return }
        let host = "127.0.0.1"
        settings.host = "\(host):8080"
        settings.isSSLEnabled = false
        Auth.auth().useEmulator(withHost: host, port: 9099)
        TrackingLog.write("uitest.emulators", ["host": host])
        NSLog("E2E: Firebase pointed at the emulators on %@ (Auth 9099, Firestore 8080)", host)
    }

    /// Launch-time state for the scenario. Called once from `AppDelegate`.
    @MainActor
    static func applyLaunchState(now: Date = .now) {
        guard isActive else { return }
        CameraSources.make = { UITestCamera() }
        ProfileCamera.standIn = UITestCamera.picture("Me", color: UIColor(red: 0.36, green: 0.62, blue: 0.16, alpha: 1))
        if ProcessInfo.processInfo.arguments.contains(madeUpCrewsArgument) { CrewActions.make = { madeUpCrews } }
        if ProcessInfo.processInfo.arguments.contains(crewPageArgument) { CircleView.madeUp = madeUpCrewPage }
        if ProcessInfo.processInfo.arguments.contains(removedArgument) {
            // As it's saved when it really happens. "Keep them there" clears it.
            CircleStore().removedFrom = [CrewRemoval(groupName: "Lab Rats", exit: CrewExit(groupID: "made-up", memberID: "me",
                                                                                         inviteCode: "K7M4QX", leftAt: now))]
        }
        // The scenario's class is a test class, and the other phone looks for it.
        DataFlags.countTestClasses = true
        DataFlags.sendsTestClasses = true
        watchMainThread()
        if ProcessInfo.processInfo.arguments.contains(classInProgressArgument) {
            addClassInProgress(now: now)
        }
    }

    @MainActor
    private static var madeUpCrewPage: CircleView.MadeUp {
        CircleView.MadeUp(crews: CrewList(crews: [CrewMembership(groupID: "made-up", groupName: "Lab Rats", inviteCode: "K7M4QX"),
                                                  CrewMembership(groupID: "made-up-2", groupName: "Roomies", inviteCode: "R4T9WZ")]),
                          members: [Member(id: "me", displayName: "Ana"), Member(id: "ben", displayName: "Ben"),
                                    Member(id: "jo", displayName: "Jo"), Member(id: "long", displayName: "Maximiliana Rosenberg")],
                          myID: "me")
    }

    /// What I typed on the welcome, until the app closes.
    @MainActor private static var madeUpName = ""

    /// Nothing of it is saved.
    @MainActor
    private static var madeUpCrews: CrewActions {
        let labRats = CrewMembership(groupID: "made-up", groupName: "Lab Rats", inviteCode: "K7M4QX")
        return CrewActions(isConnected: true, myID: { "me" }, myName: { madeUpName }, saveName: { madeUpName = $0 },
                           find: { code in
                               if InviteCode.normalize(code) == "ZZZZZZ" { throw CircleError.codeNotFound }
                               return nil
                           },
                           create: { name in CrewMembership(groupID: labRats.groupID, groupName: name, inviteCode: labRats.inviteCode) },
                           join: { _ in labRats },
                           finishStarted: { nil },
                           members: { _ in
                               AsyncStream { friends in
                                   let me = Member(id: "me", displayName: "Ana")
                                   friends.yield([me])
                                   Task {
                                       try? await Task.sleep(for: .seconds(8))
                                       friends.yield([me, Member(id: "ben", displayName: "Ben"), Member(id: "jo", displayName: "Jo")])
                                       friends.finish()
                                   }
                               }
                           })
    }

    /// Writes "uitest.main_thread_stuck" to the log when the app doesn't answer for 3 seconds, and how long
    /// it took in the end. The script writes down what the app is doing at that moment (scripts/e2e/lib.sh).
    private static func watchMainThread() {
        let thread = Thread {
            while true {
                let asked = Date(), answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + 3) == .timedOut {
                    TrackingLog.write("uitest.main_thread_stuck", [:])
                    answered.wait()
                    TrackingLog.write("uitest.main_thread_back", ["seconds": Date().timeIntervalSince(asked).rounded()])
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        thread.name = "uitest.watchdog"
        thread.start()
    }

    /// A test class from 5 minutes ago to 2 minutes from now (minute precision, like the timetable),
    /// so its photo window (5 min before start to 5 min after end) is open now and closes about
    /// 7 minutes later: the class counts from then on. Added once per launch that asks for it; an earlier one with the same name
    /// is replaced so relaunches stay deterministic.
    @MainActor
    private static func addClassInProgress(now: Date) {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: now)
        let minuteNow = Int(now.timeIntervalSince(day) / 60)
        let startMinute = max(0, minuteNow - 5)
        let endMinute = min(24 * 60 - 1, minuteNow + 2)

        var schedule = TrackingEngine.shared.schedule
        let old = Set(schedule.meetings.filter { $0.className == className }.map(\.placeID))
        schedule.meetings.removeAll { $0.className == className }
        schedule.places.removeAll { old.contains($0.id) }

        let place = WatchedPlace(id: UUID().uuidString, name: className, kind: .building,
                                 latitude: 51.5007, longitude: -0.1246, radius: 150)
        let meeting = ClassMeeting(id: UUID().uuidString, className: className, placeID: place.id,
                                   weekday: calendar.component(.weekday, from: now),
                                   startMinute: startMinute, endMinute: endMinute,
                                   termStart: day, termEnd: day, isTest: true)
        schedule.places.append(place)
        schedule.meetings.append(meeting)
        TrackingEngine.shared.schedule = schedule
        TrackingLog.write("uitest.class_added", ["start": startMinute, "end": endMinute])
    }
}

/// The simulator's camera in test mode: both cameras at once, always the same two pictures.
private final class UITestCamera: CameraSource {
    var permission: CameraPermission { .granted }
    var onChange: ((CameraSourceState) -> Void)?

    private static let pictures: [CameraSide: UIImage] = [
        .back: picture("Class photo", color: UIColor(red: 0.05, green: 0.55, blue: 0.60, alpha: 1)),
        .front: picture("Selfie", color: UIColor(red: 0.85, green: 0.10, blue: 0.65, alpha: 1)),
    ]

    private lazy var previews: [CameraSide: CALayer] = Self.pictures.mapValues { picture in
        let layer = CALayer()
        layer.contents = picture.cgImage
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        return layer
    }

    func requestPermission(_ done: @escaping (Bool) -> Void) { done(true) }

    func start(_ side: CameraSide) {
        onChange?(CameraSourceState(isRunning: true, takesBoth: true, sides: [.back, .front], previews: previews, hasFlash: true))
    }

    func stop() { onChange?(CameraSourceState(takesBoth: true, sides: [.back, .front])) }

    func take(flash: Bool, _ done: @escaping ([CameraSide: UIImage]) -> Void) {
        DispatchQueue.main.async { done(Self.pictures) }
    }

    /// One plain colour, upright (3:4), with a word on it.
    static func picture(_ word: String, color: UIColor) -> UIImage {
        let size = CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let text = word as NSString
            let look: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 110, weight: .bold), .foregroundColor: UIColor.white]
            let room = text.size(withAttributes: look)
            text.draw(at: CGPoint(x: (size.width - room.width) / 2, y: (size.height - room.height) / 2), withAttributes: look)
        }
    }
}
#endif
