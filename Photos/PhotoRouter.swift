import SwiftUI

/// The one way to the camera: a class-start reminder tap (`AppDelegate`), the Snap button and "Take the
/// photo now". The root view observes it through `.cameraRouting()` and presents the camera full screen.
/// Whatever is open over the app is closed first (`ScreenCloser`).
@MainActor
final class PhotoRouter: ObservableObject {
    static let shared = PhotoRouter()

    struct CameraRequest: Identifiable, Equatable {
        let id = UUID()
        let occurrenceID: String
    }

    /// The camera that's open, or nil.
    @Published var cameraRequest: CameraRequest?
    /// The screens in its way are closing: nothing else may come up.
    private(set) var isOpening = false
    private var latest: CameraRequest?
    private let closeScreens: @MainActor () async -> Void

    init(closeScreens: @escaping @MainActor () async -> Void = {
        // First: closed by the camera, neither the badge nor the recap has been seen.
        BadgeCenter.shared.standAside()
        RecapCenter.shared.interrupted()
        await ScreenCloser.closeAll()
        TabRouter.shared.stories = nil
    }) {
        self.closeScreens = closeScreens
    }

    /// A class-start reminder was tapped.
    func openCamera(occurrenceID: String) {
        TrackingLog.write("class_reminder", ["action": "tapped", "occurrence": occurrenceID])
        show(occurrenceID: occurrenceID)
    }

    func show(occurrenceID: String) {
        Task { await present(occurrenceID: occurrenceID) }
    }

    func present(occurrenceID: String) async {
        // Already open for this class, maybe with a photo waiting to be posted: leave it.
        guard cameraRequest?.occurrenceID != occurrenceID else { return }
        let request = CameraRequest(occurrenceID: occurrenceID)
        latest = request
        cameraRequest = nil
        isOpening = true
        await closeScreens()
        // Another class's reminder was tapped meanwhile: that one wins.
        guard latest == request else { return }
        cameraRequest = request
        isOpening = false
    }
}

@MainActor
struct CameraRouting: ViewModifier {
    @ObservedObject var router = PhotoRouter.shared
    /// The classes on now that have their photo. The Snap button is gone for them, so the tabs no longer
    /// notice when one ends.
    @State private var photographed: Set<String> = []
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $router.cameraRequest) { request in
            CameraCheckInView(occurrenceID: request.occurrenceID)
        }
        .onReceive(tick) { _ in
            let now = CheckInStatus.photographedNow()
            let hasEnded = !photographed.isSubset(of: now)
            photographed = now
            // It gets its result now, not the next time the app comes to the front.
            if hasEnded, ResultBackfill.run() > 0 { AppDataModel.shared.reload() }
        }
    }
}

extension View {
    /// Apply once at the app root: presents the camera when it's asked for.
    func cameraRouting() -> some View { modifier(CameraRouting()) }
}
