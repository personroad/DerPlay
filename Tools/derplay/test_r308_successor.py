"""R308 OEM-only exit source contract and reversible successor evidence."""
import json
import unittest
from r308_successor import ROOT, SCOPE, digest, recover_current
from r299_method_migration import check_oem_exit
from test_glass_ui import CONTROLLER, method


class OEMOnlyExitTests(unittest.TestCase):
    def test_exact_successor_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_oem_only_exit_no_added_fullscreen_controls(self):
        check_oem_exit(self, CONTROLLER, method)
        show = method(CONTROLLER, 'showFullscreen')
        self.assertNotIn('controller.isModalInPresentation = false', show)
        self.assertNotIn('UIButton(', show)
        self.assertIn('container.addSubview(videoSurface)', method(CONTROLLER, 'installFullscreenSurface'))
        self.assertIn('videoSurface.isUserInteractionEnabled = enabled', method(CONTROLLER, 'refreshFullscreenInteraction'))
        handler = method(CONTROLLER, 'handleCarPlayVehicleButtonRequest')
        self.assertIn('case .exit:\n', handler)
        self.assertIn('exitFullscreenAnimated()', handler)
        self.assertEqual(CONTROLLER.count('exitFullscreenAnimated()'), 2)  # declaration and OEM call

    def test_oem_source_filter_retained(self):
        native = (ROOT / 'App/NativeReceiver.swift').read_text()
        route = native.split('case .vehicleButton:', 1)[1].split('case .parkedVideoPlayback:', 1)[0]
        self.assertIn('if source == "local" {', native)
        self.assertIn('CarPlayVehicleButtonPolicy.hasRecentLocalPreviewTap(', route)
        self.assertIn('lastLocalPreviewTouchUptime = nil // one request per local tap', route)
        self.assertIn('activeMediaSessions.first === state else {', route)
        self.assertLess(route.index('guard pairedLocalTap'), route.index('return RTSPResponse()'))
        self.assertLess(route.index('return RTSPResponse()'), route.index('self.onCarUIRequested?()'))
        self.assertIn('self.isCurrentGeneration(expectedGeneration)', route)
        self.assertEqual(native.count('self.onCarUIRequested?()'), 1)
        self.assertIn('receiver.onCarUIRequested =', CONTROLLER)
        self.assertIn('handleCarPlayVehicleButtonRequest()', CONTROLLER)
