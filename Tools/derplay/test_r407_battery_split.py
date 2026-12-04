"""R407 portable runtime-model and UIKit integration checks (not device execution)."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class BatterySplitTests(unittest.TestCase):
    def test_model(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp)/'smoke'
            files = ['App/'+name+'.swift' for name in ['ModeRegionGeometry','CarPlayDisplayGeometry','CarPlayGeometrySession','CarPlayGeometryEditor','CarPlayGeometryWire']]+['Sources/TDSCarKitCore/'+name+'.swift' for name in ['ANTBMSProtocol','ANTBMSCardConfiguration']]+['Tools/derplay/CarPlayBatterySplitSmoke.swift']
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),'-o',str(exe)],check=True,timeout=90)
            result=subprocess.run([str(exe)],check=True,capture_output=True,text=True,timeout=30)
            print(result.stdout.strip()); self.assertRegex(result.stdout,r'PASS [1-9][0-9]+ assertions')
    def test_runtime_uses_one_plan(self):
        source=(ROOT/'App/ReceiverViewController.swift').read_text()
        for token in ('snapshot.localBatteryLayerPlan','antBMS.displayEnabled','candidate = split','videoSurface.setLiveTouchPlan(frames.touchPlan)','antBMS.placeLiveCard(in: container, frame: frames.battery, adaptive: frames.adaptiveBMS)','partialStartup ? nil : livePaneFrames','antBMS.restoreLiveCardPlacement()'):
            self.assertIn(token,source)
        self.assertEqual(source.count('H264Surface()'),1)
        self.assertIn('antBMS.onDisplayEnabledChanged',source)
        self.assertIn('liveBMSWantsInteraction = false',source)
        self.assertIn('UIApplication.shared.applicationState == .active',source.split('private func refreshLiveBMSInteraction()',1)[1].split('private func refreshFullscreenInteraction()',1)[0])
        self.assertIn('store.read(scope) == saved',source)
        self.assertIn('CarPlayGeometryEditor.replaceLocalBatterySplit',source)
    def test_local_panel_never_changes_external_bitmap(self):
        overlay=(ROOT/'App/BMSOverlay.swift').read_text()
        panel=overlay.split('private func refreshIndependentPanel()',1)[1].split('private var cachedText',1)[0]
        for token in ('localLabel','configuration.background.opacity','detailAlarm','rows[0]'):
            self.assertIn(token,panel)
        for token in ('onImage?','cachedImage =','cachedText ='):
            self.assertNotIn(token,panel)
        self.assertIn('onImage?(cachedImage, configuration)',overlay)
        self.assertIn('adaptivePanel = false',overlay.split('func restorePlacement()',1)[1])
        self.assertNotIn('localBatterySplit',(ROOT/'App/CarPlayGeometryWire.swift').read_text())
