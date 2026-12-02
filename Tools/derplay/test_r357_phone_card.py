import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class PhoneCardTests(unittest.TestCase):
    def test_projection_and_lifecycle(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            subprocess.run(['swiftc',str(ROOT/'App/CarPlayPhoneCard.swift'),str(ROOT/'Tools/derplay/CarPlayPhoneCardSmoke.swift'),'-o',str(exe)],check=True)
            result = subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            print(result.stdout.strip()); self.assertIn('PASS 945 assertions',result.stdout)
    def test_detached_and_private(self):
        s=(ROOT/'App/CarPlayPhoneCard.swift').read_text()
        self.assertIn('showNumber: Bool = false',s)
        self.assertIn('isUserInteractionEnabled = false',s)
        self.assertIn('else { clear(); return }',s)
        self.assertNotIn('UserDefaults',s)
        self.assertNotIn('import Contacts',s)
        self.assertNotIn('import CallKit',s)
        self.assertNotIn('CarPlayPhoneCardView',(ROOT/'App/ReceiverViewController.swift').read_text())
