"""R388: geometry evidence has privacy-safe monotonic timeline metadata."""
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class GeometryTimelineTests(unittest.TestCase):
    def test_monotonic_record_metadata_and_session_context(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = (ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text()
            (root / 'Geometry.swift').write_text(
                source.replace('import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif')
            )
            (root / 'main.swift').write_text(r'''import Foundation
var history = FullscreenSafeAreaGeometry.EvidenceHistory()
history.beginSession(configuration: "plannedRaster=1920x1080 policy=measured", uptime: 12.125)
history.append("layout A", uptime: 12.125)
history.append("layout B", uptime: 12.875)
history.endSession(uptime: 13.250)
let report = history.report!
precondition(report.contains("record=1 uptime=12.125s session=1 plannedRaster=1920x1080 policy=measured session began"))
precondition(report.contains("record=2 uptime=12.125s session=1 plannedRaster=1920x1080 policy=measured layout A"))
precondition(report.contains("record=3 uptime=12.875s session=1 plannedRaster=1920x1080 policy=measured layout B"))
precondition(report.contains("record=4 uptime=13.250s session=1 plannedRaster=1920x1080 policy=measured session ended"))
precondition(report.contains("clock=process-uptime-seconds"))
let beforeClear = history.report!
history.clear()
precondition(history.report == nil)
history.append("outside session", uptime: .infinity)
precondition(history.report!.contains("record=5 uptime=0.000s outside session"))
precondition(!history.report!.contains("session=1"))
print("R388 timeline: 9 assertions passed")
''')
            exe = root / 'smoke'
            subprocess.run(
                ['swiftc', '-swift-version', '5', str(root / 'Geometry.swift'), str(root / 'main.swift'), '-o', str(exe)],
                check=True, timeout=90,
            )
            result = subprocess.run([str(exe)], capture_output=True, text=True, check=True, timeout=30)
            self.assertIn('9 assertions passed', result.stdout)
            print(result.stdout.strip())

    def test_runtime_uses_monotonic_uptime_not_wall_clock(self):
        source = (ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text()
        history = source.split('struct EvidenceHistory', 1)[1].split('enum Orientation', 1)[0]
        self.assertIn('ProcessInfo.processInfo.systemUptime', history)
        self.assertIn('recordSequence += 1', history)
        self.assertNotIn('Date()', history)
        self.assertIn('Locale(identifier: "en_US_POSIX")', history)


if __name__ == '__main__':
    unittest.main(verbosity=2)
