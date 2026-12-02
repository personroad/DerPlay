import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class MediaMetadataTests(unittest.TestCase):
    def test_model_and_evidence(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            files = ['App/CarPlayMediaMetadata.swift','Sources/TDSCarKitCore/IAP2.swift','Sources/TDSCarKitCore/Binary.swift','Sources/TDSCarKitCore/Localization.swift','Tools/derplay/CarPlayMediaMetadataSmoke.swift']
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),'-o',str(exe)],check=True)
            result = subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            print(result.stdout.strip())
            self.assertRegex(result.stdout,r'PASS \d+ assertions')
    def test_scope(self):
        s=(ROOT/'App/SameDeviceProbe.swift').read_text()
        self.assertIn('guard active, authenticated, identified, controlConnected, expectsLocalControl else { return false }',s)
        self.assertIn('mediaEvidence.reset()\n        evidenceControlAvailable = false\n        active = false',s)
        self.assertIn('if authenticated, identified, controlConnected, expectsLocalControl { mediaEvidence.observe(message) }',s)
        self.assertEqual(sum(p.read_text().count('beginMediaEvidence(') for p in (ROOT/'App').glob('*.swift')),2)
