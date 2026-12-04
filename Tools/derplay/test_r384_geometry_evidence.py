"""R384: geometry-only diagnostics use the actual production geometry predicates."""
import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]

class GeometryEvidenceTests(unittest.TestCase):
    def test_runtime_integration(self):
        source = (ROOT / 'App/ReceiverViewController.swift').read_text()
        # Both legacy live panes and startup-reserved strips count as multi-region.
        body = source.split('private func updateFullscreenSurfaceGeometry(force:', 1)[1].split('private func exitFullscreenAnimated()', 1)[0]
        self.assertIn('let reserved = startupReservedStrip(in: container, insets: insets)', body)
        self.assertIn('let frames = partialStartup ? nil : livePaneFrames(in: container)', body)
        self.assertIn('recordFullscreenGeometryEvidence(in: container, insets: insets, multiRegion: frames != nil || reserved != nil, plannedSurface: plannedSurface)', body)
        self.assertIn('guard evidence != lastFullscreenGeometryEvidence else { return }', source)
        self.assertIn('lastFullscreenGeometryEvidence = nil', source)
        self.assertIn('guard usesLocalPhoneAutoGeometry, fullscreenGeometryHistory.hasActiveSession, let liveDisplay else { return }', source)

    def test_production_evidence(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = (ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text()
            (root/'Geometry.swift').write_text(source.replace('import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            (root/'main.swift').write_text(r'''import Foundation
let g = FullscreenSafeAreaGeometry.self
let raster = CGSize(width: 1920, height: 1080)
let viewport = CGRect(x: 0, y: 0, width: 960, height: 540)
func evidence(_ actual: CGSize?, _ presentation: CGSize?, _ bounds: CGRect, _ stable: Bool, _ protocolOK: Bool, _ multi: Bool = false) -> String {
    g.evidenceLine(width: 1920, height: 1080, raster: actual, presentation: presentation, viewport: bounds, stable: stable, protocolEligible: protocolOK, measuredInsets: .init(top: 0, left: 44, bottom: 21, right: 0), appliedInsets: .zero, multiRegion: multi)
}
let valid = evidence(raster, raster, viewport, true, true)
precondition(valid.contains("fullCanvasEligible=true"))
precondition(valid.contains("measuredTLBR=0.00,44.00,21.00,0.00"))
precondition(valid.contains("appliedFallbackTLBR=0.00,0.00,0.00,0.00"))
precondition(evidence(nil, raster, viewport, true, true).contains("raster=unknown"))
precondition(evidence(nil, raster, viewport, true, true).contains("fullCanvasEligible=false"))
precondition(evidence(raster, CGSize(width: 4, height: 3), viewport, true, true).contains("presentationOK=false"))
precondition(evidence(raster, raster, .zero, true, true).contains("viewportOK=false"))
precondition(evidence(raster, raster, viewport, false, true).contains("fullCanvasEligible=false"))
precondition(evidence(raster, raster, viewport, true, false).contains("fullCanvasEligible=false"))
precondition(evidence(raster, raster, viewport, true, true, true).contains("multiRegion=true"))
precondition(evidence(CGSize(width: CGFloat.infinity, height: 1080), raster, viewport, true, true).contains("raster=invalidx1080.00"))
precondition(valid == evidence(raster, raster, viewport, true, true))
print("R384 geometry evidence: 12 assertions passed")
''')
            exe = root/'smoke'
            subprocess.run(['swiftc','-swift-version','5',str(root/'Geometry.swift'),str(root/'main.swift'),'-o',str(exe)],check=True,timeout=90)
            result = subprocess.run([str(exe)],capture_output=True,text=True,check=True,timeout=30)
            self.assertIn('12 assertions passed',result.stdout)
            print(result.stdout.strip())
