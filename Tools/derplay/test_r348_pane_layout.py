import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class PaneLayoutTests(unittest.TestCase):
    def test_geometry(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / 'smoke'
            files = ('App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','App/CarPlayGeometryEditor.swift','App/CarPlayPaneLayoutEditor.swift','Tools/derplay/CarPlayPaneLayoutSmoke.swift')
            subprocess.run(['swiftc', *(str(ROOT / f) for f in files), '-o', str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertRegex(result.stdout, r'PASS [1-9][0-9]* assertions')
            print(result.stdout.strip())
    def test_settings_wiring(self):
        source = (ROOT/'App/ReceiverViewController.swift').read_text()
        block = source.split('let visualRows',1)[1].split('let resetRows',1)[0]
        for marker in ('definition.localPolicy.display','CarPlayPanePreviewController','self.connectionSettingsEditable','self.currentPreferenceScope == scope','store.read(scope) == saved','editPaneRegion(definition','store.save(next, mode: scope)'):
            self.assertIn(marker,block)
        self.assertIn('SettingsSection("可视化布局编辑"',source)
        self.assertNotIn('CarPlayPaneLayoutEditor',(ROOT/'App/CarPlayInfo.swift').read_text())
