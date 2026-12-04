"""R241 integration guards; real UIKit behavior still requires an iPhone."""
import hashlib, json, unittest
from pathlib import Path
from test_glass_ui import CONTROLLER, method
import candidate_lock
guard = candidate_lock.for_revision('R253')

class LocalGeometryTests(unittest.TestCase):
    def test_only_local_iphone_auto_uses_evidence(self):
        self.assertIn('UIDevice.current.userInterfaceIdiom == .phone && isLocalCarPlayOnly', CONTROLLER)
        self.assertIn('usesLocalPhoneGeometry && followsCarScreen', CONTROLLER)
        self.assertIn('guard usesLocalPhoneAutoGeometry', method(CONTROLLER, 'localPhoneAutoRatio'))
        self.assertIn('modeControl.selectedSegmentIndex == 1 && outputMode == .browser && !videoOutputSwitch.isOn', CONTROLLER)

    def test_capture_requires_real_settled_fullscreen(self):
        body = method(CONTROLLER, 'captureLocalDisplayEvidence')
        for token in ('fullscreenEntryID == nil', 'fullscreenExitRotationID == nil', 'let controller = fullscreenController', 'controller.viewIfLoaded === container', 'scene.interfaceOrientation.isLandscape', 'scene.activationState == .foregroundActive', 'container.bounds.size == window.bounds.size', 'scene.statusBarManager?.isStatusBarHidden == true', 'transitionCoordinator == nil', 'FullscreenSafeAreaGeometry.plan(', 'let content = geometry.contentRect', 'evidence.protocolSafeArea(for: signature, rasterWidth: 1280, rasterHeight: 720) != nil'):
            self.assertIn(token, body)
        for token in ('restartCarPlay(', 'toggleReceiver(', 'requestGeometryUpdate(', 'asyncAfter'):
            self.assertNotIn(token, body)

    def test_cache_has_display_signature_and_version(self):
        sig = method(CONTROLLER, 'localDisplaySignature')
        for token in ('screen.bounds.size', 'screen.nativeBounds.size', 'screen.scale', 'screen.nativeScale', 'operatingSystemVersionString'):
            self.assertIn(token, sig)
        read = method(CONTROLLER, 'prepareLocalDisplayGeometry')
        self.assertIn('data.count <= 4096', read)
        self.assertIn('localPhoneFullscreenGeometry.v3', CONTROLLER)
        self.assertIn('JSONDecoder().decode(LocalPhoneGeometryEvidence.self', read)
        self.assertIn('return signature.landscapeCanvasRatio', method(CONTROLLER, 'localPhoneAutoRatio'))
        self.assertIn('prepareLocalDisplayGeometry(for: scene)', method(CONTROLLER, 'viewDidLayoutSubviews'))
        self.assertIn('prepareLocalDisplayGeometry(for: scene)', method(CONTROLLER, 'captureLocalDisplayEvidence'))
        self.assertIn('localDisplayEvidence != evidence', method(CONTROLLER, 'captureLocalDisplayEvidence'))

    def test_local_ratio_must_fit_existing_encoder_bounds(self):
        plan = method(CONTROLLER, 'planDisplay')
        self.assertIn('let localFit = localRatio.flatMap', plan)
        self.assertIn('if let ratio = localRatio, localFit != nil', plan)
        self.assertIn('requestedRatio = (cap.width, cap.height)', plan)
        self.assertIn('localSafeAreaUsed: localFit != nil', plan)
        self.assertIn('initial default; no usable screen ratio', method(CONTROLLER, 'configureDisplay'))

    def test_fullscreen_video_safe_area_without_button_relocation(self):
        # The approved full-canvas protocol path has zero outer video insets;
        # other paths retain measured safe-area geometry. The exit control stays safe.
        from r299_method_migration import contains, ordered, absent, check_oem_exit
        show = method(CONTROLLER, 'showFullscreen')
        install = method(CONTROLLER, 'installFullscreenSurface')
        contains(self, show, 'self?.updateFullscreenSurfaceGeometry()',
                 'self.updateFullscreenSurfaceGeometry(force: true)')
        check_oem_exit(self, CONTROLLER, method)
        ordered(self, install, 'NSLayoutConstraint.deactivate(inlineVideoConstraints)',
                'NSLayoutConstraint.deactivate(fullscreenSurfaceConstraints)', 'videoSurface.transform = .identity',
                'NSLayoutConstraint.activate(fullscreenSurfaceConstraints)', 'updateFullscreenSurfaceGeometry(force: true)',
                'container.layoutIfNeeded()')
        for edge in ('leading', 'trailing', 'top', 'bottom'):
            contains(self, install, f'videoSurface.{edge}Anchor.constraint(equalTo: container.{edge}Anchor')
        update = method(CONTROLLER, 'updateFullscreenSurfaceGeometry')
        contains(self, update, 'videoSurface.superview === container', 'fullscreenSurfaceConstraints.count == 4',
                 'let insets = fullscreenVideoInsets(in: container)', 'constraint.constant = value')
        insets = method(CONTROLLER, 'fullscreenVideoInsets')
        contains(self, insets, 'guard usesLocalPhoneAutoGeometry else { return .zero }',
                 'fullscreenEntryID == nil', 'fullscreenExitRotationID == nil',
                 'fullscreenController?.geometryTransitioning != true',
                 'FullscreenSafeAreaGeometry.allowsFullCanvasViewport(',
                 'FullscreenSafeAreaGeometry.plan(', 'container.safeAreaInsets')
        absent(self, CONTROLLER, 'fullscreenExitButton', 'addFullscreenExitButton', 'refreshFullscreenExitButton')
        contains(self, method(CONTROLLER, 'configureStartupGeometry'), 'if usesLocalPhoneAutoGeometry, plan.localSafeAreaUsed',
                 'config.localProtocolSafeArea = localDisplayEvidence?.protocolSafeArea')
        contains(self, method(CONTROLLER, 'toggleReceiver'), 'let measured = config.localProtocolSafeArea.map',
                 'let dynamic = config.dynamicDisplayProfile != nil',
                 'CarPlayGeometryWire.decide(config.officialGeometrySnapshot,',
                 'localFullCanvasActive = CarPlayGeometryWire.permitsLocalFullCanvas(measured: measured,',
                 'width: config.width, height: config.height, decision: decision, dynamic: dynamic)')
        contains(self, method(CONTROLLER, 'stop'), 'localFullCanvasActive = false')

    def test_lock_scope_and_history(self):
        path = guard.ROOT / 'DerPlay/R240-candidate-lock.json'
        old = json.loads(path.read_text())
        new = json.loads((guard.ROOT / 'DerPlay/R241-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(path.read_bytes()), new['immediate_parent_lock_sha256'])
        self.assertEqual(old['historical_lock_sha256'], new['historical_lock_sha256'])
        self.assertEqual(old['additional_geometry_files'], new['additional_geometry_files'])
        self.assertEqual({n for n in old['files'] if old['files'][n] != new['files'][n]}, {'App/ReceiverViewController.swift'})
        self.assertEqual({n for n in old['methods'] if old['methods'][n] != new['methods'][n]}, {'configureDisplay'})
        self.assertEqual(set(new['methods']) - set(old['methods']), {'planDisplay', 'showFullscreen'})
        for name in ('configureDisplay', 'planDisplay', 'showFullscreen'):
            guard.check_method(self, name, CONTROLLER, method)

if __name__ == '__main__': unittest.main(verbosity=2)
