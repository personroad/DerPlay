import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class CardMountTests(unittest.TestCase):
    def test_mount_plan(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            files = ['App/'+name+'.swift' for name in ['ModeRegionGeometry','CarPlayDisplayGeometry','CarPlayGeometrySession','CarPlayMediaMetadata','CarPlayMusicCard','CarPlayPhoneCard','CarPlayNavigationCard','CarPlayContentCoordinator','CarPlayCardMount']]+['Sources/TDSCarKitCore/'+name+'.swift' for name in ['IAP2','Binary','Localization']]+['Tools/derplay/CarPlayCardMountSmoke.swift']
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),'-o',str(exe)],check=True)
            result = subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            print(result.stdout.strip()); self.assertIn('PASS 821 assertions',result.stdout)
    def test_wire_isolation(self):
        for name in ['CarPlayGeometryWire']:
            self.assertNotIn('CarPlayCardMount',(ROOT/f'App/{name}.swift').read_text())
