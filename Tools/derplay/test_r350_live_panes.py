import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class LivePaneTests(unittest.TestCase):
    def test_plan(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            files = ['App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','Tools/derplay/CarPlayLivePaneSmoke.swift']
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),'-o',str(exe)],check=True)
            result = subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            self.assertIn('PASS 44 assertions',result.stdout)
            print(result.stdout.strip())
    def test_runtime_isolation(self):
        s=(ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertEqual(s.count('H264Surface()'),1)
        for token in ('snapshot.mode == currentPreferenceScope','scene.interfaceOrientation.isLandscape','antBMS.placeLiveCard','restoreLivePanePlacement()','livePaneSnapshot = nil','videoSurface.releaseAllTouches()'):
            self.assertIn(token,s)
        self.assertIn('controller.preferredTransition = .zoom',s)
        overlay=(ROOT/'App/BMSOverlay.swift').read_text()
        self.assertIn('container.addSubview(imageView)',overlay)
        self.assertIn('surface.addSubview(imageView)',overlay)
        self.assertIn('if !independentRegion, let surface',overlay)
        self.assertNotIn('LivePanePlan',(ROOT/'App/CarPlayGeometryWire.swift').read_text())
