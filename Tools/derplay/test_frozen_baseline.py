"""Current source integrity and pending-protocol functional protection (R332)."""
import json, pathlib, unittest
from current_source_integrity import verify
ROOT = pathlib.Path(__file__).resolve().parents[2]
LOCK = ROOT / 'DerPlay/R337-current-source.json'
class FrozenBaselineTests(unittest.TestCase):
    def test_current_runtime_inventory(self):
        self.assertEqual(verify(ROOT, json.loads(LOCK.read_text())), [])
    def test_pending_protocols_not_enabled(self):
        api = (ROOT/'App/DerPlayExtensionAPI.swift').read_text()
        bridge = (ROOT/'App/DerPlayUpstreamBridge.swift').read_text()
        for id in ('derplay.easyconnection','derplay.iccoa.direct'):
            self.assertRegex(api, rf'id: "{id.replace(".", r"[.]")}"[^\n]*availability: \.development')
        self.assertIn('attributes: .disabled', bridge)
if __name__ == '__main__': unittest.main(verbosity=2)
