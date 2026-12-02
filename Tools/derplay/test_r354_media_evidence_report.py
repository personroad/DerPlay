import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class MediaEvidenceReportTests(unittest.TestCase):
    def test_report(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            files = ['App/CarPlayMediaMetadata.swift','Sources/TDSCarKitCore/IAP2.swift','Sources/TDSCarKitCore/Binary.swift','Sources/TDSCarKitCore/Localization.swift','Tools/derplay/CarPlayMediaEvidenceReportSmoke.swift']
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),'-o',str(exe)],check=True)
            result = subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            print(result.stdout.strip()); self.assertIn('PASS 18 assertions',result.stdout)
    def test_wiring(self):
        p=(ROOT/'App/SameDeviceProbe.swift').read_text(); ui=(ROOT/'App/ReceiverViewController.swift').read_text(); r=(ROOT/'App/NativeReceiver.swift').read_text()
        start=p.split('func beginMediaEvidence()',1)[1].split('func freezeMediaEvidence',1)[0]
        self.assertIn('evidenceControlAvailable, !mediaEvidence.enabled',start)
        self.assertIn('freeze(token)',start); self.assertNotIn('send(',start)
        self.assertIn('self.outputMode == .browser, !self.videoOutputSwitch.isOn, self.sameDevice.beginMediaEvidence()',ui)
        self.assertIn('self?.sameDevice.didRetireControl()',ui)
        self.assertIn('self.onControlRetired?()',r)
        self.assertIn('backgrounded() {\n        sameDevice.endMediaEvidence()',ui)
        self.assertIn('.localOnly: true, .expirationDate:',ui)
        self.assertNotIn('UserDefaults',start)
