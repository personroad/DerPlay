import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class TouchRouterTests(unittest.TestCase):
    def test_router(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            files = ['App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','Tools/derplay/CarPlayTouchRouterSmoke.swift']
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),'-o',str(exe)],check=True)
            result = subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            self.assertRegex(result.stdout, r'PASS [1-9][0-9]* assertions')
            print(result.stdout.strip())
    def test_protocol_isolation(self):
        for f in ('App/CarPlayGeometryWire.swift','App/CarPlayInfo.swift','App/NativeReceiver.swift'):
            self.assertNotIn('TouchRouter',(ROOT/f).read_text())
