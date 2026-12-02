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
    match = re.search(r'(?m)^\s*(?:(?:override|@discardableResult|private)\s+)*func\s+' + re.escape(name) + r'\s*\(', source)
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
        self.assertIn('evidence.preservingVerifiedInsets(from: previous)', capture)

    def test_canvas_ratio_is_derived_separately_from_content_ratio(self):
        evidence = CONTROLLER.split('struct LocalPhoneGeometryEvidence: Codable, Equatable {', 1)[1]
        canvas = method(evidence, 'canvasRatio')
        self.assertIn('current.logicalLongSide', canvas)
        self.assertIn('current.logicalShortSide', canvas)
        self.assertIn('containerWidth - current.logicalLongSide', canvas)
        self.assertIn('containerHeight - current.logicalShortSide', canvas)
        ratio = method(CONTROLLER, 'localPhoneAutoRatio')
        self.assertIn('let canvasRatio = signature.landscapeCanvasRatio', ratio)
        self.assertIn('if let evidence = localDisplayEvidence, evidence.protocolSafeArea(for: signature', ratio)
        self.assertIn('evidence.protocolSafeArea(for: signature', ratio)

    def test_no_unmeasured_landscape_safe_area_is_invented(self):
        capture = method(CONTROLLER, 'captureLocalDisplayEvidence')
        self.assertIn('container.safeAreaInsets.left', capture)
        self.assertIn('container.safeAreaInsets.right', capture)
        self.assertNotIn('view.safeAreaInsets.top *', capture)
        self.assertNotIn('requestGeometryUpdate', capture)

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
