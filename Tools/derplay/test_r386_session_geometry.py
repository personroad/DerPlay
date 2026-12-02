"""Geometry report attribution survives truncation and manual clear."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]

class SessionGeometryTests(unittest.TestCase):
    def test_session_attribution(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = (ROOT/'App/FullscreenSafeAreaGeometry.swift').read_text()
            (root/'Geometry.swift').write_text(source.replace('import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            (root/'main.swift').write_text('''import Foundation
var h = FullscreenSafeAreaGeometry.EvidenceHistory()
let a = CarPlayGeometryWire.Rect(x: 10, y: 0, width: 90, height: 50)
let b = CarPlayGeometryWire.Rect(x: 20, y: 0, width: 80, height: 50)
let measured = CarPlayGeometryWire.startupEvidence(measured: a, width: 100, height: 50, decision: .unchanged, dynamic: false)
precondition(measured.contains("measuredSafeXYWH=10,0,90,50 plannedSafeXYWH=10,0,90,50 policy=measured"))
let explicit = CarPlayGeometryWire.startupEvidence(measured: a, width: 100, height: 50, decision: .safeArea(b, drawOutside: false), dynamic: false)
precondition(explicit.contains("measuredSafeXYWH=10,0,90,50 plannedSafeXYWH=20,0,80,50 policy=explicit drawOutside=false"))
precondition(CarPlayGeometryWire.startupEvidence(measured: nil, width: 100, height: 50, decision: .invalid, dynamic: false).contains("plannedSafeXYWH=0,0,100,50 policy=fallback"))
precondition(CarPlayGeometryWire.startupEvidence(measured: a, width: 100, height: 50, decision: .dynamicConflict, dynamic: true).contains("plannedSafeXYWH=unknown policy=dynamic"))
h.beginSession(configuration: measured)
h.append("sample")
h.endSession()
h.beginSession(configuration: explicit)
h.append("sample")
precondition(h.report!.contains("session=1 "+measured+" sample"))
precondition(h.report!.contains("session=2 "+explicit+" sample"))
for _ in 1...130 { h.append("sample") }
precondition(!h.report!.contains("session=1 "))
precondition(h.report!.contains("session=2 "+explicit+" sample"))
h.clear()
precondition(h.report == nil)
h.append("after clear")
precondition(h.report!.contains("session=2 "+explicit+" after clear"))
h.endSession()
let ended = h.report
h.endSession()
precondition(h.report == ended)
h.beginSession(configuration: measured)
precondition(h.report!.contains("session=3 "+measured+" session began"))
print("R386: 12 assertions passed")
''')
            exe = root/'smoke'
            subprocess.run(['swiftc','-swift-version','5',str(root/'Geometry.swift'),*(str(ROOT/f) for f in ['App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','App/CarPlayGeometryWire.swift']),str(root/'main.swift'),'-o',str(exe)],check=True,timeout=90)
            result=subprocess.run([str(exe)],capture_output=True,text=True,check=True,timeout=30)
            self.assertIn('12 assertions passed',result.stdout)
            print(result.stdout.strip())
    def test_startup_integration(self):
        source=(ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertIn('fullscreenGeometryHistory.beginSession(configuration: CarPlayGeometryWire.startupEvidence(',source)
        self.assertIn('fullscreenGeometryHistory.endSession()',source)
