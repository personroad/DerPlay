"""Behavioral protection of official geometry and local composition."""
import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class DisplayGeometryTests(unittest.TestCase):
    def test_geometry_and_composition(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / 'smoke'
            subprocess.run(['swiftc', *(str(ROOT / f) for f in ('App/ModeRegionGeometry.swift', 'App/CarPlayDisplayGeometry.swift', 'Tools/derplay/CarPlayDisplayGeometrySmoke.swift')), '-o', str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertRegex(result.stdout, r'PASS [1-9][0-9]* assertions')
            print(result.stdout.strip())
