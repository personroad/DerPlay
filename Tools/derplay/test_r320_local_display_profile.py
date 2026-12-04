"""R320 startup display profile and independent canvas/safe-area geometry guards."""
from current_source_integrity import ROOT, verify_bytes
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONTROLLER = verify_bytes(ROOT, 'App/ReceiverViewController.swift', (ROOT / 'App/ReceiverViewController.swift').read_bytes()).decode()


def method(source: str, name: str) -> str:
    match = re.search(r'(?m)^\s*(?:(?:override|@objc|@discardableResult|private)\s+)*func\s+' + re.escape(name) + r'\s*\(', source)
    if not match:
        raise AssertionError(f'missing method {name}')
    start = source.find('{', match.end())
    depth = 0
    for i in range(start, len(source)):
        if source[i] == '{': depth += 1
        elif source[i] == '}':
            depth -= 1
            if depth == 0: return source[start:i+1]
    raise AssertionError(f'unclosed method {name}')


class R320LocalDisplayProfileTests(unittest.TestCase):
    def test_device_profile_is_captured_during_home_layout_before_session(self):
        layout = method(CONTROLLER, 'viewDidLayoutSubviews')
        prepare = method(CONTROLLER, 'prepareLocalDisplayGeometry')
        self.assertIn('prepareLocalDisplayGeometry(for: scene)', layout)
        self.assertIn('screen.bounds.size', method(CONTROLLER, 'localDisplaySignature'))
        self.assertIn('screen.nativeBounds.size', method(CONTROLLER, 'localDisplaySignature'))
        self.assertIn('screen.scale', method(CONTROLLER, 'localDisplaySignature'))
        self.assertIn('screen.nativeScale', method(CONTROLLER, 'localDisplaySignature'))
        self.assertNotIn('running', prepare)
        self.assertNotIn('displayedVideo', prepare)
        self.assertIn('saved.signature == signature', prepare)
        self.assertIn('data.count <= 4096', prepare)

    def test_landscape_safe_area_still_requires_real_settled_fullscreen(self):
        capture = method(CONTROLLER, 'captureLocalDisplayEvidence')
        for token in ('fullscreenEntryID == nil', 'fullscreenExitRotationID == nil', 'let controller = fullscreenController', 'controller.viewIfLoaded === container', 'scene.interfaceOrientation.isLandscape',
                      'container.bounds.size == window.bounds.size',
                      'scene.statusBarManager?.isStatusBarHidden == true',
                      'controller.transitionCoordinator == nil',
                      'FullscreenSafeAreaGeometry.plan('):
            self.assertIn(token, capture)
        self.assertIn('prepareLocalDisplayGeometry(for: scene)', capture)
        self.assertIn('localDisplayEvidence = evidence', capture)
        self.assertNotIn('preservingVerifiedInsets', capture)

    def test_canvas_ratio_is_derived_separately_from_content_ratio(self):
        evidence = CONTROLLER.split('struct LocalPhoneGeometryEvidence: Codable, Equatable {', 1)[1]
        canvas = method(evidence, 'canvasRatio')
        self.assertIn('current.logicalLongSide', canvas)
        self.assertIn('current.logicalShortSide', canvas)
        self.assertIn('containerWidth - current.logicalLongSide', canvas)
        self.assertIn('containerHeight - current.logicalShortSide', canvas)
        ratio = method(CONTROLLER, 'localPhoneAutoRatio')
        self.assertIn('return signature.landscapeCanvasRatio', ratio)
        self.assertNotIn('protocolSafeArea(', ratio)
        self.assertNotIn('localDisplayEvidence?', ratio)

    def test_no_unmeasured_landscape_safe_area_is_invented(self):
        capture = method(CONTROLLER, 'captureLocalDisplayEvidence')
        self.assertIn('container.safeAreaInsets.left', capture)
        self.assertIn('container.safeAreaInsets.right', capture)
        self.assertNotIn('view.safeAreaInsets.top *', capture)
        self.assertNotIn('requestGeometryUpdate', capture)

    def test_native_orientation_recovery_and_settled_measurement_retry(self):
        show = method(CONTROLLER, 'showFullscreen')
        self.assertLess(show.index('setNeedsUpdateOfSupportedInterfaceOrientations()'),
                        show.index('present(controller, animated: true)'))
        self.assertIn('self.recoverFullscreenSceneOrientation(controller)', show)
        self.assertIn('self.retrySettledLocalDisplayCapture(controller)', show)
        recover = method(CONTROLLER, 'recoverFullscreenSceneOrientation')
        for token in ('fullscreenController === controller', 'fullscreenEntryID == nil',
                      'fullscreenExitRotationID == nil', '!fullscreenStopPending',
                      'scene.interfaceOrientation.isLandscape != (controller.orientationMask == .landscape)',
                      'scene.requestGeometryUpdate(.iOS(interfaceOrientations: controller.orientationMask))'):
            self.assertIn(token, recover)
        retry = method(CONTROLLER, 'retrySettledLocalDisplayCapture')
        for token in ('DispatchQueue.main.async', 'self.fullscreenController === controller',
                      'self.fullscreenEntryID == nil', 'self.fullscreenExitRotationID == nil',
                      'self.captureLocalDisplayEvidence()'):
            self.assertIn(token, retry)
        self.assertNotIn('asyncAfter', retry)
        self.assertNotIn('restartCarPlay', retry)
        self.assertIn('R396 safe-area measurement deferred', method(CONTROLLER, 'captureLocalDisplayEvidence'))

    def test_preconnection_calibration_is_cache_miss_only_and_precedes_wire_plan(self):
        begin = method(CONTROLLER, 'beginLocalCalibrationIfNeeded')
        for token in ('guard usesLocalPhoneAutoGeometry, !running, !waitingForNetwork, !restartingAutomatically',
                      'localDisplayEvidence?.protocolSafeArea(for: signature, rasterWidth: plan.width, rasterHeight: plan.height) == nil',
                      'localCalibrationAttemptedSignature != signature',
                      'NativeVideoFullscreenController(orientationMask: .landscape)',
                      'present(controller, animated: true)', 'self.localCalibrationPresented = true',
                      'self.finishLocalCalibration(id, controller: controller, measured: false)'):
            self.assertIn(token, begin)
        toggle = method(CONTROLLER, 'toggleReceiver')
        self.assertLess(toggle.index('if beginLocalCalibrationIfNeeded() { return }'), toggle.index('configureDisplay(&config)'))
        self.assertNotIn('beginLocalCalibrationIfNeeded()', method(CONTROLLER, 'viewDidLayoutSubviews'))
        self.assertNotIn('beginLocalCalibrationIfNeeded()', method(CONTROLLER, 'showFullscreen'))

    def test_measurement_uses_attached_destination_not_detached_home(self):
        capture = method(CONTROLLER, 'captureLocalDisplayEvidence')
        for token in ('localCalibrationPresented, localCalibrationMayResume',
                      'let window = container.window, let scene = window.windowScene',
                      'scene === localDisplayScene', 'scene.interfaceOrientation.isLandscape',
                      'container.bounds.size == window.bounds.size', 'controller.transitionCoordinator == nil'):
            self.assertIn(token, capture)
        self.assertNotIn('viewIfLoaded?.window?.windowScene', capture)
        self.assertIn('localDisplayScene = scene', method(CONTROLLER, 'prepareLocalDisplayGeometry'))
        self.assertIn('viewIfLoaded?.window?.windowScene ?? localDisplayScene', method(CONTROLLER, 'localPhoneAutoRatio'))

    def test_preconnection_resume_is_single_foreground_generation(self):
        resume = method(CONTROLLER, 'scheduleLocalCalibrationResumeIfNeeded')
        for token in ('self.localCalibrationResumeID == id', 'scene.activationState == .foregroundActive',
                      'self.inlineGeometryTransitionID == nil, self.transitionCoordinator == nil',
                      'self.localCalibrationPortraitRequestID != id', 'scene.interfaceOrientation == .portrait',
                      '!self.running, !self.waitingForNetwork, self.usesLocalPhoneAutoGeometry'):
            self.assertIn(token, resume)
        self.assertLess(resume.index('self.localCalibrationResumeID = nil'), resume.index('self.toggleReceiver()'))
        resign = method(CONTROLLER, 'willResignActive')
        self.assertIn('localCalibrationMayResume = false', resign)
        self.assertIn('localCalibrationResumeID = nil', resign)
        finish = method(CONTROLLER, 'finishLocalCalibration')
        self.assertIn('controller.dismiss(animated: true, completion: settled)', finish)
        self.assertIn('guard self.localCalibrationMayResume else { return }', finish)
        self.assertNotIn('restartCarPlay', finish)

    def test_standalone_local_geometry_smoke_runner(self):
        result = subprocess.run(['python', str(ROOT / 'Tools/derplay/run_local_geometry_smoke.py')],
                                check=True, capture_output=True, text=True)
        self.assertIn('R241 local geometry smoke:', result.stdout)

    def test_canvas_geometry_smoke(self):
        source = CONTROLLER
        start = source.index('struct LocalPhoneGeometryEvidence: Codable, Equatable {')
        end = source.index('// R258: protocol rectangle in encoded raster pixels', start)
        evidence = source[start:end]
        info = (ROOT / 'App/CarPlayInfo.swift').read_text()
        local_start = info.index('struct LocalProtocolSafeArea: Equatable {')
        local = info[local_start:]
        with tempfile.TemporaryDirectory(prefix='r320-geometry-') as temp:
            temp = Path(temp)
            (temp / 'Geometry.swift').write_text('import Foundation\n' + evidence + '\n' + local)
            (temp / 'main.swift').write_text('''import Foundation
let sig = LocalPhoneGeometryEvidence.ScreenSignature(logicalShortSide: 402, logicalLongSide: 874,
  nativeShortSide: 1206, nativeLongSide: 2622, scale: 3, nativeScale: 3, systemVersion: "test")
var e = LocalPhoneGeometryEvidence(signature: sig, width: 780, height: 360, containerWidth: 874, containerHeight: 402)
e.measuredInsets = .init(top: 0, left: 59, bottom: 21, right: 59)
precondition(e.canvasRatio(for: sig)?.width == 437 && e.canvasRatio(for: sig)?.height == 201)
precondition(e.ratio(for: sig)?.width == 13 && e.ratio(for: sig)?.height == 6)
precondition(e.canvasRatio(for: sig)?.width != e.ratio(for: sig)?.width)
let changed = LocalPhoneGeometryEvidence.ScreenSignature(logicalShortSide: 390, logicalLongSide: 844,
  nativeShortSide: 1170, nativeLongSide: 2532, scale: 3, nativeScale: 3, systemVersion: "test")
precondition(e.canvasRatio(for: changed) == nil)
precondition(e.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) != nil)
print("R320 canvas/content geometry PASS")
''')
            subprocess.run(['swiftc', str(temp / 'Geometry.swift'), str(temp / 'main.swift'), '-o', str(temp / 'smoke')], check=True)
            subprocess.run([str(temp / 'smoke')], check=True)


if __name__ == '__main__':
    unittest.main(verbosity=2)
