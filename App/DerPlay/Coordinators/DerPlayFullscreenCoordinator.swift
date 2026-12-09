import UIKit

// R518 source geometry and UIKit Zoom configuration. Surface ownership and
// lifecycle remain in the receiver until the Apple/real-device integration is validated.
@MainActor enum DerPlayFullscreenCoordinator {
    static func canUseNativeZoom(view: UIView, inlineVideoContainer: UIView, mask: UIInterfaceOrientationMask) -> Bool {
        guard let window = view.window, let scene = window.windowScene,
              scene.activationState == .foregroundActive, inlineVideoContainer.window === window,
              !inlineVideoContainer.isHidden, !inlineVideoContainer.bounds.isEmpty,
              (mask == .portrait ? scene.interfaceOrientation.isPortrait : scene.interfaceOrientation.isLandscape),
              (mask == .portrait ? view.bounds.height >= view.bounds.width : view.bounds.width >= view.bounds.height) else { return false }
        let source = inlineVideoContainer.convert(inlineVideoContainer.bounds, to: window)
        guard window.bounds.contains(source) else { return false }
        // The upstream scroll view can clip a source even when it is inside the window.
        var ancestor = inlineVideoContainer.superview
        while let current = ancestor {
            if current.clipsToBounds && !current.convert(current.bounds, to: window).contains(source) { return false }
            ancestor = current.superview
        }
        return true
    }

    @available(iOS 18.0, macCatalyst 18.0, *)
    static func configureZoom(_ controller: NativeVideoFullscreenController, source: @escaping () -> UIView?) {
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { _ in false }
        controller.preferredTransition = .zoom(options: options) { _ in source() }
    }
}
