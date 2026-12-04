"""R252 OEM requestUI handoff and guarded fullscreen action; not device acceptance."""
import hashlib
import json
import unittest
from pathlib import Path

import candidate_lock

guard = candidate_lock.for_revision('R253')
from test_glass_ui import CONTROLLER, method

ROOT = Path(__file__).resolve().parents[2]
NATIVE = (ROOT / 'App/NativeReceiver.swift').read_text()
POLICY = (ROOT / 'App/CarPlayVehicleButtonPolicy.swift').read_text()
WORKFLOW = (ROOT / '.github/workflows/build-ipa.yml').read_text()
PROJECT = (ROOT / 'TDSCarKit.xcodeproj/project.pbxproj').read_text()


class VehicleButtonTests(unittest.TestCase):
    def test_requestui_classification_preserves_parked_video_exclusion(self):
        for token in [
            'commandType == "requestUI"',
            'url.hasPrefix("videoplayback")',
            'case vehicleButton',
            'case parkedVideoPlayback',
            'case unrelated',
        ]:
            self.assertIn(token, POLICY)
        self.assertIn('CarPlayVehicleButtonPolicy.classify(commandType: type, url: url)', NATIVE)
        self.assertIn('R252: parked-video requestUI ignored', NATIVE)

    def test_callback_is_current_session_and_generation_guarded(self):
        for token in [
            'private let lifecycleLock = NSLock()',
            'var isActive: Bool',
            'func retire()',
            'sessions[id]?.retire()',
            'self.isCurrentGeneration(expectedGeneration)',
            'state.isActive',
        ]:
            self.assertIn(token, NATIVE)
        self.assertIn('sessions.values.forEach { $0.retire(); $0.media?.stop() }', NATIVE)

    def test_oem_callback_only_toggles_existing_fullscreen_transitions(self):
        self.assertIn('receiver.onCarUIRequested = { [weak self] in self?.handleCarPlayVehicleButtonRequest() }', CONTROLLER)
        handler = method(CONTROLLER, 'handleCarPlayVehicleButtonRequest')
        for token in [
            'running: running',
            'displayedVideo: displayedVideo',
            'vehicleButtonEnabled: sessionHasVehicleButton',
            'UIApplication.shared.applicationState == .active',
            'showFullscreen()',
            'exitFullscreenAnimated()',
        ]:
            self.assertIn(token, handler)
        for forbidden in ['revealSettings(', 'present(', 'toggleReceiver(', 'receiver.stop(']:
            self.assertNotIn(forbidden, handler)

    def test_disabled_button_and_transition_guards_are_explicit(self):
        for token in [
            'guard running, displayedVideo, vehicleButtonEnabled, appActive, !transitionInProgress',
            'return isFullscreen ? .exit : .enter',
        ]:
            self.assertIn(token, POLICY)
        self.assertIn('sessionHasVehicleButton = false', method(CONTROLLER, 'stop'))
        self.assertIn('sessionHasVehicleButton = CarPlayInfo.vehicleButtonSize(in: config) != nil', CONTROLLER)

    def test_legacy_exit_overlay_remains_removed_after_oem_validation(self):
        self.assertNotIn('fullscreenButton.addTarget(self, action: #selector(showFullscreen)', CONTROLLER)
        from r299_method_migration import check_oem_exit
        check_oem_exit(self, CONTROLLER, method)
        for retired in ('fullscreenExitButton', 'addFullscreenExitButton', 'refreshFullscreenExitButton'):
            self.assertNotIn(retired, CONTROLLER)

    def test_policy_smoke_and_xcode_project_are_wired(self):
        self.assertIn('CarPlayVehicleButtonPolicy.swift', PROJECT)
        self.assertIn('CarPlayVehicleButtonSmoke.swift -o /tmp/derplay-carplay-vehicle-button', WORKFLOW)
        self.assertIn('/tmp/derplay-carplay-vehicle-button', WORKFLOW)
        preflight = (ROOT / 'Tools/derplay/preflight.py').read_text()
        self.assertIn('App/CarPlayVehicleButtonPolicy.swift', preflight)

    def test_fullscreen_transition_methods_remain_protected(self):
        for name in ['showFullscreen', 'addFullscreenExitButton', 'exitFullscreenAnimated', 'animateFullscreenReturn']:
            guard.check_method(self, name, CONTROLLER, method)
        guard.check_method(self, 'handleCarPlayVehicleButtonRequest', CONTROLLER, method)

    def test_current_inventory_replaces_r252_parent_lineage(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)
        self.assertTrue((ROOT / 'DerPlay/R252-candidate-lock.json').is_file())
        self.assertIn('App/ReceiverViewController.swift', guard.LOCK['files'])


if __name__ == '__main__':
    unittest.main()
