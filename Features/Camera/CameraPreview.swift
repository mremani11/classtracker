import SwiftUI
import UIKit

/// Shows a camera's live picture, filling its frame. The layer belongs to the `CameraSource`; two of
/// these can swap layers (flip) without rebuilding anything.
struct CameraPreview: UIViewRepresentable {
    let layer: CALayer?

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: HostView, context: Context) { view.show(layer) }

    final class HostView: UIView {
        private var shown: CALayer?

        func show(_ next: CALayer?) {
            if next === shown, next == nil || next?.superlayer === layer { return }
            withoutAnimation {
                // The other view may already have taken it: a layer has one parent.
                if let shown, shown !== next, shown.superlayer === layer { shown.removeFromSuperlayer() }
                if let next {
                    layer.addSublayer(next)
                    next.frame = bounds
                }
                shown = next
            }
            tellShown()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            tellShown()
        }

        /// The camera can only be turned upright once its picture is on screen (`CameraRotation`).
        private func tellShown() {
            guard window != nil, let shown, shown.superlayer === layer else { return }
            (shown as? LivePreviewLayer)?.onShown?()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let shown, shown.superlayer === layer else { return }
            withoutAnimation { shown.frame = bounds }
        }

        private func withoutAnimation(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            change()
            CATransaction.commit()
        }
    }
}
