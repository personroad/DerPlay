"""R383: never remove local safe-area protection during UIKit geometry transitions."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class StableFullscreenViewportTests(unittest.TestCase):
    def test_runtime_gate_requires_settled_fullscreen_geometry(self):
        source = (ROOT / 'App/ReceiverViewController.swift').read_text()
        body = source.split('private func fullscreenVideoInsets(in container: UIView)', 1)[1].split('\n    }', 1)[0]
        self.assertIn('fullscreenEntryID == nil', body)
        self.assertIn('fullscreenExitRotationID == nil', body)
        self.assertIn('fullscreenController?.geometryTransitioning != true', body)
        self.assertIn('allowsFullCanvasViewport(container.bounds,', body)

    def test_production_geometry_requires_stable_viewport(self):
        source = (ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text()
        with tempfile.TemporaryDirectory(prefix='r383-stable-viewport-') as temp:
            root = Path(temp)
            portable = source.replace('import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif')
            (root / 'Geometry.swift').write_text(portable)
            (root / 'main.swift').write_text(r'''import Foundation
let g = FullscreenSafeAreaGeometry.self
var count = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    precondition(value(), label); count += 1
}
let matching = CGRect(x: 0, y: 0, width: 1920, height: 1080)
let wrong = CGRect(x: 0, y: 0, width: 800, height: 600)
check(g.allowsFullCanvasViewport(matching, width: 1920, height: 1080, isStable: true), "settled matching viewport permits full canvas")
check(!g.allowsFullCanvasViewport(matching, width: 1920, height: 1080, isStable: false), "matching intermediate viewport remains inset")
check(!g.allowsFullCanvasViewport(wrong, width: 1920, height: 1080, isStable: true), "settled mismatched viewport remains inset")
check(!g.allowsFullCanvasViewport(wrong, width: 1920, height: 1080, isStable: false), "unstable mismatched viewport remains inset")
check(!g.allowsFullCanvasViewport(.zero, width: 1920, height: 1080, isStable: true), "empty viewport rejected")
check(!g.allowsFullCanvasViewport(matching, width: 0, height: 1080, isStable: true), "invalid canvas rejected")
print("R383 stable viewport: 6 assertions passed")
''')
            exe = root / 'smoke'
            subprocess.run(['swiftc', '-swift-version', '5', str(root / 'Geometry.swift'), str(root / 'main.swift'), '-o', str(exe)], check=True, timeout=90)
            result = subprocess.run([str(exe)], capture_output=True, text=True, check=True, timeout=30)
            self.assertIn('6 assertions passed', result.stdout)
            print(result.stdout.strip())


if __name__ == '__main__':
    unittest.main(verbosity=2)
