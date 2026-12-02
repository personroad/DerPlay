import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class SettingsEditingTests(unittest.TestCase):
    def test_settings_editing(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / 'smoke'
            files = ('App/ModeRegionGeometry.swift', 'App/CarPlayDisplayGeometry.swift', 'App/CarPlayGeometrySession.swift', 'App/CarPlayGeometryEditor.swift', 'Tools/derplay/CarPlaySettingsEditingSmoke.swift')
            subprocess.run(['swiftc', *(str(ROOT / f) for f in files), '-o', str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertRegex(result.stdout, r'PASS [1-9][0-9]* assertions')
            print(result.stdout.strip())
    def test_settings_wiring(self):
        source = (ROOT / 'App/ReceiverViewController.swift').read_text()
        section = source.split('private func officialGeometryPage()', 1)[1].split('fileprivate func displayPage()', 1)[0]
        for marker in ('AdvancedField.allCases', 'PaneItem.Content.allCases', 'editAdvanced(definition', 'editPane(definition', 'SettingsSection("高级参数候选"', 'SettingsSection("多来源内容候选"'):
            self.assertIn(marker, section)
        for name, end in (('let advancedRows', 'let paneRows'), ('let paneRows', 'let resetRows')):
            block = section.split(name, 1)[1].split(end, 1)[0]
            self.assertIn('self.connectionSettingsEditable', block)
            self.assertIn('self.currentPreferenceScope == scope', block)
            self.assertIn('store.read(scope) == saved', block)
            self.assertIn('store.save(next, mode: scope)', block)
