"""Conservative wire policy behavioral regression."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class GeometryWireTests(unittest.TestCase):
    def test_wire_policy(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / 'smoke'
            subprocess.run(['swiftc', *(str(ROOT / f) for f in ('App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','App/CarPlayGeometryWire.swift','Tools/derplay/CarPlayGeometryWireSmoke.swift')), '-o', str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertRegex(result.stdout, r'PASS [1-9][0-9]* assertions')
            print(result.stdout.strip())
