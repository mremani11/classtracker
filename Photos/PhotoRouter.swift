import SwiftUI

/// Routes a photo-nudge tap to the camera. AppDelegate sets `cameraRequest` (from the notification's
/// userInfo); the root view observes it through `.photoNudgeRouting()` and presents the camera full screen.
@MainActor
final class PhotoRouter: ObservableObject {
    static let shared = PhotoRouter()

    struct CameraRequest: Identifiable, Equatable {
        let id = UUID()
        let occurrenceID: String
    }

    @Published var cameraRequest: CameraRequest?

    func openCamera(occurrenceID: String) {
        TrackingLog.write("photo_nudge", ["action": "tapped", "occurrence": occurrenceID])
        cameraRequest = CameraRequest(occurrenceID: occurrenceID)
    }
}

@MainActor
struct PhotoNudgeRouting: ViewModifier {
    @ObservedObject var router = PhotoRouter.shared

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $router.cameraRequest) { request in
            CameraCheckInView(occurrenceID: request.occurrenceID)
        }
    }
}

extension View {
    /// Apply once at the app root: presents the camera when a photo nudge is tapped.
    func photoNudgeRouting() -> some View { modifier(PhotoNudgeRouting()) }
}
