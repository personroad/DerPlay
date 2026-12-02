import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class PaneRegionTests(unittest.TestCase):
    def test_pane_regions(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / 'smoke'
            files = ('App/ModeRegionGeometry.swift', 'App/CarPlayDisplayGeometry.swift', 'App/CarPlayGeometrySession.swift', 'App/CarPlayGeometryEditor.swift', 'Tools/derplay/CarPlayPaneRegionSmoke.swift')
            subprocess.run(['swiftc', *(str(ROOT / f) for f in files), '-o', str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertRegex(result.stdout, r'PASS [1-9][0-9]* assertions')
            print(result.stdout.strip())
    def test_region_settings_wiring(self):
        source = (ROOT / 'App/ReceiverViewController.swift').read_text()
        block = source.split('let paneRegionRows', 1)[1].split('let resetRows', 1)[0]
        for marker in ('editPaneRegion(definition', 'self.connectionSettingsEditable', 'self.currentPreferenceScope == scope', 'store.read(scope) == saved', 'store.save(next, mode: scope)'):
            self.assertIn(marker, block)
        self.assertIn('SettingsSection("内容独立显示区域"', source)
        self.assertNotIn('paneRegionCandidates', (ROOT / 'App/CarPlayInfo.swift').read_text())
