import unittest
from pathlib import Path
from test_changed_regressions import select,groups,GROUPS
class Tests(unittest.TestCase):
    def test_selection(self):
        self.assertEqual(select(['README.md']),[])
        self.assertEqual(select(['App/DerPlay/Views/Example.swift']),['ui'])
        self.assertEqual(select(['Modules/Unknown.swift']),list(GROUPS))
        self.assertEqual(groups(''),list(GROUPS))
    def test_gates(self):
        s=(Path(__file__).resolve().parents[1]/'.github/workflows/ios-build.yml').read_text()
        self.assertNotIn('\n  candidate-product-protection:',s)
        for gate in ('test_derplay_transplants.sh','test_derplay_settings_fusion.sh','test_coarse_bms_provider.py','test_bms.sh','test_bms_display.sh'): self.assertIn(gate,s)
        self.assertIn('matrix.mode == \'standalone\'',s)
if __name__=='__main__': unittest.main()
