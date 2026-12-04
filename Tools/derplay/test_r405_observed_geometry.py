"""R405 model-frame evidence, not a pixel or device test."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
class ObservedGeometryTests(unittest.TestCase):
    def test_geometry(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)
            (p/'Geometry.swift').write_text((ROOT/'App/FullscreenSafeAreaGeometry.swift').read_text().replace('import CoreGraphics','#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            (p/'main.swift').write_text('''import Foundation
let v = CGRect(x: 0, y: 0, width: 800, height: 400)
let short = CGRect(x: 0, y: 0, width: 800, height: 380)
let g = FullscreenSafeAreaGeometry.self
let unknown = "observedBottomGap=unknown frameMatchesPlan=unknown"
precondition(g.observedBottomEvidence(viewport: v, planned: v, observed: v, stable: true) == "observedBottomGap=0.00 frameMatchesPlan=yes")
precondition(g.observedBottomEvidence(viewport: v, planned: v, observed: short, stable: true) == "observedBottomGap=20.00 frameMatchesPlan=no")
precondition(g.observedBottomEvidence(viewport: v, planned: short, observed: short, stable: true) == "observedBottomGap=20.00 frameMatchesPlan=yes")
precondition(g.observedBottomEvidence(viewport: v, planned: v, observed: v, stable: false) == unknown)
precondition(g.observedBottomEvidence(viewport: v, planned: v, observed: .zero, stable: true) == unknown)
precondition(g.observedBottomEvidence(viewport: v, planned: v, observed: CGRect(x: 10, y: 0, width: 790, height: 400), stable: true) == "observedBottomGap=0.00 frameMatchesPlan=no")
print("R405 six geometry assertions passed")
''')
            subprocess.run(['swiftc','-swift-version','5',str(p/'Geometry.swift'),str(p/'main.swift'),'-o',str(p/'smoke')],check=True,timeout=90)
            subprocess.run([str(p/'smoke')],check=True,timeout=30)
    def test_integration(self):
        s=(ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertIn('observed: videoSurface.frame',s)
        self.assertIn('stable: stable && container.window != nil && videoSurface.transform.isIdentity',s)
