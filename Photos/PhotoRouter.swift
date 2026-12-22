import SwiftUI

/// Routes a class-start reminder tap to the camera. AppDelegate sets `cameraRequest` (from the
/// notification's userInfo); the root view observes it through `.cameraRouting()` and presents the
/// camera full screen.
@MainActor
final class PhotoRouter: ObservableObject {
    static let shared = PhotoRouter()

    struct CameraRequest: Identifiable, Equatable {
        let id = UUID()
        let occurrenceID: String
    }

    @Published var cameraRequest: CameraRequest?

    func openCamera(occurrenceID: String) {
        TrackingLog.write("class_reminder", ["action": "tapped", "occurrence": occurrenceID])
        cameraRequest = CameraRequest(occurrenceID: occurrenceID)
    }
}

@MainActor
struct CameraRouting: ViewModifier {
    @ObservedObject var router = PhotoRouter.shared

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $router.cameraRequest) { request in
            CameraCheckInView(occurrenceID: request.occurrenceID)
        }
    }
}

extension View {
    /// Apply once at the app root: presents the camera when a class-start reminder is tapped.
    func cameraRouting() -> some View { modifier(CameraRouting()) }
}
