import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class PaneLayerTests(unittest.TestCase):
    def test_layer_plan(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / 'smoke'
            files = ('App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','App/CarPlayGeometryEditor.swift','Tools/derplay/CarPlayPaneLayerSmoke.swift')
            subprocess.run(['swiftc', *(str(ROOT / f) for f in files), '-o', str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertRegex(result.stdout, r'PASS [1-9][0-9]* assertions')
            print(result.stdout.strip())
    def test_settings_and_wire_isolation(self):
        source = (ROOT/'App/ReceiverViewController.swift').read_text()
        block = source.split('let layerRows',1)[1].split('let visualRows',1)[0]
        for marker in ('self.connectionSettingsEditable','self.currentPreferenceScope == scope','store.read(scope) == saved','editPaneLayer(definition','store.save(next, mode: scope)'):
            self.assertIn(marker,block)
        self.assertIn('SettingsSection("图层顺序与触控候选"',source)
        for f in ('App/CarPlayInfo.swift','App/CarPlayGeometryWire.swift'):
            self.assertNotIn('layerCandidate',(ROOT/f).read_text())
