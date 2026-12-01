"""R333: current inventory replaces retired historical reconstruction checks."""
import json, unittest
from current_source_integrity import ROOT, verify

class RecoveryInventoryTests(unittest.TestCase):
    def test_current_inventory(self):
        self.assertEqual(verify(ROOT, json.loads((ROOT / 'DerPlay/R337-current-source.json').read_text())), [])
