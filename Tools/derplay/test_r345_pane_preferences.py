import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class PanePreferencesTests(unittest.TestCase):
    def test_pane_preferences(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / 'smoke'
            files = ('App/ModeRegionGeometry.swift', 'App/CarPlayDisplayGeometry.swift', 'App/CarPlayGeometrySession.swift', 'App/CarPlayGeometryEditor.swift', 'Tools/derplay/CarPlayPanePreferencesSmoke.swift')
            subprocess.run(['swiftc', *(str(ROOT / f) for f in files), '-o', str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertRegex(result.stdout, r'PASS [1-9][0-9]* assertions')
            print(result.stdout.strip())
