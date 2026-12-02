import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class MusicCardTests(unittest.TestCase):
    def test_projection(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            files = ['App/CarPlayMusicCard.swift','App/CarPlayMediaMetadata.swift','Sources/TDSCarKitCore/IAP2.swift','Sources/TDSCarKitCore/Binary.swift','Sources/TDSCarKitCore/Localization.swift','Tools/derplay/CarPlayMusicCardSmoke.swift']
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),'-o',str(exe)],check=True)
            result = subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            print(result.stdout.strip()); self.assertIn('PASS 319 assertions',result.stdout)
    def test_detached(self):
        s = (ROOT/'App/CarPlayMusicCard.swift').read_text()
        self.assertIn('isUserInteractionEnabled = false',s)
        self.assertIn('guard let state else { clear(); return }',s)
        self.assertIn('CGImageSourceThumbnailMaxPixelSize: 256',s)
        self.assertNotIn('CarPlayMusicCardView', (ROOT/'App/ReceiverViewController.swift').read_text())
