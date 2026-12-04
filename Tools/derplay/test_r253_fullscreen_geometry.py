"""R253 safe-area geometry integration guards; not UIKit/device acceptance."""
import json
import unittest
from pathlib import Path

from current_source_integrity import verify
from test_glass_ui import CONTROLLER, method

ROOT = Path(__file__).resolve().parents[2]
GEOMETRY = (ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text()
SURFACE = (ROOT / 'App/H264Surface.swift').read_text()


class FullscreenGeometryTests(unittest.TestCase):
    def test_portrait_avoids_top_cutout_but_keeps_home_indicator_area(self):
        self.assertIn('case .portrait:', GEOMETRY)
        self.assertIn('safeAreaInsets.top', GEOMETRY)
        self.assertIn('height: bounds.height - top', GEOMETRY)
        self.assertIn('The bottom Home', GEOMETRY)
        self.assertNotIn('bounds.height - top - bottom', GEOMETRY)

    def test_landscape_uses_actual_left_right_insets_and_conservative_ambiguity(self):
        self.assertIn('case .landscape:', GEOMETRY)
        self.assertIn('abs(left - right) >= sideAsymmetryThreshold', GEOMETRY)
        self.assertIn('edge: .left', GEOMETRY)
        self.assertIn('edge: .right', GEOMETRY)
        self.assertIn('edge: .bothSides', GEOMETRY)
        self.assertIn('conservativeSymmetricInsets', GEOMETRY)

    def test_notchless_and_invalid_geometry_are_handled(self):
        self.assertIn('edge: .none, confidence: .unobstructed', GEOMETRY)
        self.assertIn('values.allSatisfy(\\.isFinite)', GEOMETRY)
        self.assertIn('bounds.width > 0, bounds.height > 0', GEOMETRY)

    def test_video_aspect_fit_and_touch_mapping_share_one_geometry_function(self):
        self.assertIn('static func aspectFitRect', GEOMETRY)
        self.assertIn('static func normalizedTouch', GEOMETRY)
        normalized = method(SURFACE, 'normalized')
        self.assertIn('FullscreenSafeAreaGeometry.normalizedTouch(', normalized)
        self.assertNotIn('AVMakeRect(', normalized)

    def test_local_fullscreen_surface_and_ratio_use_the_same_plan(self):
        capture = method(CONTROLLER, 'captureLocalDisplayEvidence')
        self.assertIn('FullscreenSafeAreaGeometry.plan(', capture)
        self.assertIn('let content = geometry.contentRect', capture)
        insets = method(CONTROLLER, 'fullscreenVideoInsets')
        self.assertIn('guard usesLocalPhoneAutoGeometry', insets)
        self.assertIn('FullscreenSafeAreaGeometry.plan(', insets)
        self.assertIn('let rect = plan.contentRect', insets)
        # Legacy fallback still uses the same geometry plan; the protocol full
        # canvas intentionally uses zero view insets to retain wallpaper pixels.
        self.assertIn('if localFullCanvasRasterMatches, let liveDisplay,', insets)
        self.assertIn('fullscreenVideoInsets(in: container)', method(CONTROLLER, 'updateFullscreenSurfaceGeometry'))
        self.assertIn('self.updateFullscreenSurfaceGeometry(force: true)', method(CONTROLLER, 'showFullscreen'))

    def test_geometry_helper_is_in_app_target_and_ci_smoke(self):
        project = (ROOT / 'TDSCarKit.xcodeproj/project.pbxproj').read_text()
        workflow = (ROOT / '.github/workflows/build-ipa.yml').read_text()
        self.assertIn('path = "App/FullscreenSafeAreaGeometry.swift"', project)
        self.assertIn('FullscreenSafeAreaGeometrySmoke.swift -o /tmp/derplay-fullscreen-geometry', workflow)
        self.assertIn('/tmp/derplay-fullscreen-geometry', workflow)
        self.assertIn("'App/FullscreenSafeAreaGeometry.swift'", (ROOT / 'Tools/derplay/preflight.py').read_text())

    def test_geometry_reacts_to_layout_and_safe_area_changes(self):
        self.assertIn('updateFullscreenSurfaceGeometry()', method(CONTROLLER, 'viewDidLayoutSubviews'))
        self.assertIn('updateFullscreenSurfaceGeometry()', method(CONTROLLER, 'viewSafeAreaInsetsDidChange'))
        native = CONTROLLER.split('private final class NativeVideoFullscreenController:', 1)[1]
        for callback in ('viewDidLayoutSubviews', 'viewSafeAreaInsetsDidChange', 'viewDidAppear'):
            self.assertIn('layoutChanged?()', method(native, callback))
        show = method(CONTROLLER, 'showFullscreen')
        self.assertIn('controller.layoutChanged =', show)
        self.assertIn('self?.updateFullscreenSurfaceGeometry()', show)
        self.assertIn('self.updateFullscreenSurfaceGeometry(force: true)', show)
        update = method(CONTROLLER, 'updateFullscreenSurfaceGeometry')
        for token in ('fullscreenExitRotationID == nil',
                      'fullscreenSurfaceConstraints.count == 4', 'constraint.constant = value'):
            self.assertIn(token, update)

    def test_old_fullscreen_controls_and_nonlocal_modes_are_preserved(self):
        self.assertNotIn('private let fullscreenButton', CONTROLLER)
        self.assertNotIn('fullscreenButton.addTarget(self, action: #selector(showFullscreen)', CONTROLLER)
        from r299_method_migration import check_oem_exit
        self.assertIn('guard usesLocalPhoneAutoGeometry', method(CONTROLLER, 'fullscreenVideoInsets'))
        check_oem_exit(self, CONTROLLER, method)

    def test_detect_missing_oem_exit(self):
        from r299_method_migration import check_oem_exit
        with self.assertRaises(AssertionError):
            check_oem_exit(self, CONTROLLER.replace('            exitFullscreenAnimated()', ''), method)

    def test_geometry_cache_uses_new_semantics_without_reinterpreting_r241_data(self):
        self.assertIn('derplay.localPhoneFullscreenGeometry.v3', CONTROLLER)
        self.assertNotIn('derplay.localPhoneFullscreenGeometry.v1', CONTROLLER)
        self.assertIn('return signature.landscapeCanvasRatio', method(CONTROLLER, 'localPhoneAutoRatio'))

    def test_current_source_and_workflow_gates(self):
        manifest = ROOT / 'DerPlay/R337-current-source.json'
        self.assertEqual(verify(ROOT, json.loads(manifest.read_text())), [])
        workflow = (ROOT / '.github/workflows/build-ipa.yml').read_text()
        gates = ('python3 Tools/derplay/preflight.py',
                 'python3 Tools/derplay/current_source_integrity.py verify DerPlay/R337-current-source.json',
                 'python3 Tools/generate_project.py',
                 '      - name: Build\n',
                 'python3 -m unittest discover -s Tools/derplay -p "test_*.py"',
                 '      - name: Package\n',
                 'python3 Tools/derplay/verify_ipa.py')
        for gate in gates:
            self.assertIn(gate, workflow)
        self.assertEqual([workflow.index(g) for g in gates], sorted(workflow.index(g) for g in gates))


if __name__ == '__main__':
    unittest.main(verbosity=2)
