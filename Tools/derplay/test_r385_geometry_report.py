"""R385 bounded geometry report and explicit local clipboard integration."""
import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]

class GeometryReportTests(unittest.TestCase):
    def test_history_behavior(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = (ROOT/'App/FullscreenSafeAreaGeometry.swift').read_text()
            (root/'Geometry.swift').write_text(source.replace('import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            (root/'main.swift').write_text('''import Foundation
var history = FullscreenSafeAreaGeometry.EvidenceHistory()
precondition(history.report == nil)
history.append("first")
precondition(history.report!.contains("retained=1 dropped=0"))
for i in 1...128 { history.append("sample-\\(i)") }
let report = history.report!
precondition(report.contains("retained=128 dropped=1"))
precondition(!report.contains("first"))
precondition(report.hasSuffix("sample-128"))
precondition(report.components(separatedBy: "\\n").count == 130)
history.append("session ended")
precondition(history.report!.contains("retained=128 dropped=2"))
precondition(history.report!.hasSuffix("session ended"))
history.clear()
precondition(history.report == nil)
history.append("new session")
precondition(history.report!.contains("retained=1 dropped=0"))
print("R385 history: 10 assertions passed")
''')
            exe = root/'smoke'
            subprocess.run(['swiftc','-swift-version','5',str(root/'Geometry.swift'),str(root/'main.swift'),'-o',str(exe)],check=True,timeout=90)
            result = subprocess.run([str(exe)],capture_output=True,text=True,check=True,timeout=30)
            self.assertIn('10 assertions passed', result.stdout)
            print(result.stdout.strip())

    def test_runtime_integration(self):
        source = (ROOT/'App/ReceiverViewController.swift').read_text()
        record = source.split('private func recordFullscreenGeometryEvidence',1)[1].split('private func updateFullscreenSurfaceGeometry',1)[0]
        self.assertIn('fullscreenGeometryHistory.append(evidence)',record)
        self.assertLess(record.index('guard evidence != lastFullscreenGeometryEvidence'),record.index('fullscreenGeometryHistory.append(evidence)'))
        stop = source.split('private func stop() {',1)[1].split('startupWiFiTicket = nil',1)[0]
        self.assertIn('fullscreenGeometryHistory.endSession()',stop)
        self.assertNotIn('fullscreenGeometryHistory.clear()',stop)
        page = source.split('fileprivate func logPage()',1)[1].split('private func iPadConnectionSections',1)[0]
        self.assertIn('self.fullscreenGeometryHistory.report',page)
        self.assertIn('.localOnly: true',page)
        self.assertIn('addingTimeInterval(600)',page)
        self.assertIn('self.fullscreenGeometryHistory.clear()',page)
        self.assertIn('self.lastFullscreenGeometryEvidence = nil',page)
