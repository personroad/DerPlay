"""Behavioral protection of official geometry and local composition."""
import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class GeometrySessionTests(unittest.TestCase):
    def test_coregraphics_import_is_file_local(self):
        source = (ROOT / "App/CarPlayGeometrySession.swift").read_text()
        self.assertIn("#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif", source)

    def test_session_preferences(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / 'smoke'
            subprocess.run(['swiftc', *(str(ROOT / f) for f in ('App/ModeRegionGeometry.swift', 'App/CarPlayDisplayGeometry.swift', 'App/CarPlayGeometrySession.swift', 'Tools/derplay/CarPlayGeometrySessionSmoke.swift')), '-o', str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertRegex(result.stdout, r'PASS [1-9][0-9]* assertions')
            print(result.stdout.strip())
