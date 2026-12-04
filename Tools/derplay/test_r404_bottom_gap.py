"""R404 geometry prediction, not decoded-pixel/device verification."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class BottomGapTests(unittest.TestCase):
    def test_geometry(self):
        with tempfile.TemporaryDirectory() as temp:
            p=Path(temp)
            (p/'Geometry.swift').write_text((ROOT/'App/FullscreenSafeAreaGeometry.swift').read_text().replace('import CoreGraphics','#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            (p/'main.swift').write_text('''import Foundation
let g = FullscreenSafeAreaGeometry.self
let v = CGRect(x: 0, y: 0, width: 800, height: 400)
func check(_ surface: CGRect, _ size: CGSize?, _ expected: String) {
    precondition(g.bottomGapEvidence(viewport: v, surface: surface, presentation: size) == expected)
}
check(v, CGSize(width: 800, height: 400), "layoutBottomGap=0.00 aspectFitBottomGap=0.00")
check(v, CGSize(width: 800, height: 300), "layoutBottomGap=0.00 aspectFitBottomGap=50.00")
check(CGRect(x: 0, y: 0, width: 800, height: 380), CGSize(width: 800, height: 380), "layoutBottomGap=20.00 aspectFitBottomGap=0.00")
check(v, nil, "layoutBottomGap=0.00 aspectFitBottomGap=unknown")
check(.zero, nil, "layoutBottomGap=unknown aspectFitBottomGap=unknown")
check(v, CGSize(width: CGFloat.infinity, height: 400), "layoutBottomGap=0.00 aspectFitBottomGap=unknown")
print("R404 six geometry assertions passed")
''')
            subprocess.run(['swiftc','-swift-version','5',str(p/'Geometry.swift'),str(p/'main.swift'),'-o',str(p/'smoke')],check=True,timeout=90)
            subprocess.run([str(p/'smoke')],check=True,timeout=30)
    def test_integration(self):
        s=(ROOT/'App/ReceiverViewController.swift').read_text()
        body=s.split('private func updateFullscreenSurfaceGeometry(force:',1)[1].split('@objc private func exitFullscreenAnimated',1)[0]
        self.assertLess(body.index('let plannedSurface = CGRect'),body.index('recordFullscreenGeometryEvidence('))
        self.assertIn('height: bounds.height + constants[3] - constants[2]',body)
        self.assertIn('presentation: videoSurface.reportedVideoPresentationSize)',s)
