import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class LiveTouchTests(unittest.TestCase):
    def test_mapping(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            files = ['App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','Tools/derplay/CarPlayLiveTouchSmoke.swift']
            geometry = Path(tmp)/'FullscreenSafeAreaGeometry.swift'
            geometry.write_text((ROOT/'App/FullscreenSafeAreaGeometry.swift').read_text().replace('import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),str(geometry),'-o',str(exe)],check=True)
            result = subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            self.assertIn('PASS 4830 assertions',result.stdout)
            print(result.stdout.strip())
    def test_runtime_scope(self):
        s=(ROOT/'App/H264Surface.swift').read_text()
        c=(ROOT/'App/ReceiverViewController.swift').read_text()
        for token in ('liveRouter.begin','liveRouter.move','liveRouter.end','liveRouter.cancelAll','FullscreenSafeAreaGeometry.normalizedTouch','availableLiveFingerID','touchCaptureGeometryChanged','return captured != currentTouchCaptureGeometry()','bounds: bounds, presentation: presentation'):
            self.assertIn(token,s)
        self.assertIn('videoSurface.setLiveTouchPlan(frames.touchPlan)',c)
        self.assertIn('videoSurface.setLiveTouchPlan(nil)',c)
        self.assertIn('self?.receiver.touches(source: "local", points)',c)
