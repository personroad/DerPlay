"""Source integration checks for root rotation followed by UIKit's native Zoom."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / "App/ReceiverViewController.swift").read_text()
MEDIA = (ROOT / "App/CarPlayMediaSession.swift").read_text()


def method(name):
    return SOURCE.split("private func " + name + "(", 1)[1].split("\n    private func ", 1)[0]


class NativeZoomOrientationTests(unittest.TestCase):
    def test_local_phone_retains_root_for_ineligible_zoom(self):
        body = SOURCE.split("private func showFullscreen()", 1)[1].split(
            "private func beginLocalZoomOrientation", 1
        )[0]
        self.assertIn("(usesLocalPhoneGeometry && !canUseSettledLocalNativeZoom(mask: mask))", body)
        self.assertIn("beginRootFullscreen(mask: mask)", body)
        self.assertIn("beginRootFullscreen(mask: mask)\n            return", body)
        self.assertLess(body.index("beginRootFullscreen(mask: mask)"), body.index("NativeVideoFullscreenController(orientationMask: mask)"))
        self.assertIn("present(controller, animated: true)", body)

    def test_root_geometry_is_requested_before_deferred_modal_presentation(self):
        begin = method("beginLocalZoomOrientation")
        self.assertIn("localZoomOrientationPendingID = id", begin)
        self.assertIn("scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))", begin)
        self.assertIn("localZoomPresentation = onReady", begin)
        self.assertNotIn("present(controller, animated: true)", begin)
        complete = method("completeLocalZoomOrientation")
        for token in (
            "localZoomOrientationPendingID == id",
            "inlineGeometryTransitionID == nil",
            "scene.activationState == .foregroundActive",
            "rootOrientationMatches(mask, scene: scene)",
            "!fullscreenStopPending",
            "let presentation = localZoomPresentation",
            "presentation?()",
        ):
            self.assertIn(token, complete)

    def test_scene_transition_completion_releases_zoom_entry(self):
        body = SOURCE.split("override func viewWillTransition(to size:", 1)[1].split(
            "override func viewDidAppear", 1
        )[0]
        self.assertLess(body.index("finishInlineGeometryTransition(id)"),
                        body.index("completeLocalZoomOrientation(pending, cancelled: cancelled)"))
        self.assertLess(body.index("let cancelled = context.isCancelled"), body.index("completeLocalZoomOrientation(pending, cancelled: cancelled)"))
        self.assertIn("DispatchQueue.main.async { [weak self] in", body)
        self.assertIn("if let pending = self.localZoomOrientationPendingID", body)

    def test_native_zoom_and_single_renderer_handoff_remain(self):
        show = method("showFullscreen")
        self.assertIn("controller.preferredTransition = .zoom(options: options)", show)
        self.assertIn("controller.entryWillAppear =", show)
        self.assertIn("present(controller, animated: true)", show)
        self.assertIn("self.installFullscreenSurface(in: container)", show)
        self.assertIn("coordinateNativeZoomEntry(coordinator, controller: controller, id: entryID)", show)
        self.assertNotIn("H264Surface()", method("beginLocalZoomOrientation") + method("completeLocalZoomOrientation"))

    def test_cancelled_preparation_uses_existing_recovery_path(self):
        begin = method("beginLocalZoomOrientation")
        complete = method("completeLocalZoomOrientation")
        self.assertIn("abortNativeFullscreenEntry(id, controller: controller)", begin)
        self.assertIn("abortNativeFullscreenEntry(id, controller: controller)", complete)
        abort = method("abortNativeFullscreenEntry")
        self.assertIn("localZoomOrientationPendingID == id", abort)
        self.assertIn("localZoomPresentation = nil", abort)
        self.assertIn("restoreInlineVideoSurface()", abort)
        self.assertIn("scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))", abort)
        self.assertIn("scheduleInlinePortraitRecoveryFallback(recoveryID)", abort)
        fallback = method("scheduleInlinePortraitRecoveryFallback")
        self.assertIn("self.inlinePortraitRecoveryID == id", fallback)
        self.assertIn("self.inlineGeometryTransitionID == nil", fallback)
        self.assertIn("self.settledPreviewAction() == .refresh", fallback)
        self.assertIn("inlinePortraitRecoveryPending = false", method("handleInlinePortraitRecoveryError"))

    def test_oem_and_hid_paths_are_not_replaced(self):
        self.assertIn("sessionHasVehicleButton", method("showFullscreen"))
        self.assertIn("private func exitFullscreenAnimated()", SOURCE)
        self.assertIn('sendHID(CarPlayInfo.HID.touch, CarPlayInfo.touchReport(contacts), label: CWL("触控"))', MEDIA)


if __name__ == "__main__":
    unittest.main()
