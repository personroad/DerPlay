import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class NavigationCardTests(unittest.TestCase):
    def test_projection_and_lifecycle(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            subprocess.run(['swiftc',str(ROOT/'App/CarPlayNavigationCard.swift'),str(ROOT/'Tools/derplay/CarPlayNavigationCardSmoke.swift'),'-o',str(exe)],check=True)
            result = subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            print(result.stdout.strip()); self.assertIn('PASS 963 assertions',result.stdout)
    def test_detached_and_private(self):
        s=(ROOT/'App/CarPlayNavigationCard.swift').read_text()
        self.assertIn('not Apple wire values',s)
        self.assertIn('isUserInteractionEnabled = false',s)
        self.assertIn('else { clear(); return }',s)
        self.assertNotIn('UserDefaults',s)
        self.assertNotIn('import CoreLocation',s)
        self.assertNotIn('import MapKit',s)
        self.assertNotIn('CarPlayNavigationCardView',(ROOT/'App/ReceiverViewController.swift').read_text())
