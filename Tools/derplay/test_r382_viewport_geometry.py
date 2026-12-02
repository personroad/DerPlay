"""Full-canvas eligibility must include the actual local viewport."""
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

class ViewportGeometryTests(unittest.TestCase):
    def test_runtime_gate(self):
        source = (ROOT / 'App/ReceiverViewController.swift').read_text()
        body = source.split('private func fullscreenVideoInsets(in container: UIView)', 1)[1].split('\n    }', 1)[0]
        self.assertIn('guard usesLocalPhoneAutoGeometry else { return .zero }', body)
        self.assertIn('if localFullCanvasRasterMatches, let liveDisplay,', body)
        self.assertIn('allowsFullCanvasViewport(container.bounds,', body)
        self.assertIn('fullscreenController?.geometryTransitioning != true', body)
        self.assertIn('width: liveDisplay.width, height: liveDisplay.height, isStable: viewportIsStable) { return .zero }', body)
        self.assertIn('FullscreenSafeAreaGeometry.plan(bounds: container.bounds,', body)

    def test_production_geometry(self):
        source = (ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text()
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / 'Geometry.swift').write_text(source.replace('import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            (root / 'main.swift').write_text('''import Foundation
let g = FullscreenSafeAreaGeometry.self
func check(_ w: CGFloat, _ h: CGFloat, _ expected: Bool) {
    precondition(g.matchesViewportAspect(CGRect(x: 0, y: 0, width: w, height: h), width: 1920, height: 1080) == expected)
}
check(960, 540, true)
check(1920, 1080, true)
check(540, 960, false)
check(800, 600, false)
check(0, 540, false)
check(-960, 540, false)
check(CGFloat.infinity, 540, false)
check(960, CGFloat.nan, false)
check(959.9, 540, true)
check(950, 540, false)
print("R382 viewport: 10 assertions passed")
''')
            exe = root / 'smoke'
            subprocess.run(['swiftc', '-swift-version', '5', str(root/'Geometry.swift'), str(root/'main.swift'), '-o', str(exe)], check=True, timeout=90)
            result = subprocess.run([str(exe)], capture_output=True, text=True, check=True, timeout=30)
            self.assertIn('10 assertions passed', result.stdout)
            print(result.stdout.strip())
