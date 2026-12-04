"""Portable material checks and source wiring; UIKit interaction requires device testing."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class BMSInteractionTests(unittest.TestCase):
    def test_materials(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            (p/'main.swift').write_text('''import Foundation
let expected: [Double] = [0.45, 0.86, 1, 0]
for (i, alpha) in expected.enumerated() {
    let c = ANTBMSCardConfiguration(backgroundRawValue: i)
    precondition(c.background.rawValue == i && c.background.opacity == alpha)
}
precondition(ANTBMSCardConfiguration(backgroundRawValue: 99).background == .standard)
precondition(ANTBMSCardConfiguration().background == .standard)
print("R394 material: 6 checks passed")
''')
            subprocess.run(['swiftc',str(ROOT/'Sources/TDSCarKitCore/ANTBMSProtocol.swift'),str(ROOT/'Sources/TDSCarKitCore/ANTBMSCardConfiguration.swift'),str(p/'main.swift'),'-o',str(p/'smoke')],check=True,timeout=90)
            subprocess.run([str(p/'smoke')],check=True,timeout=30)
    def test_interaction_is_local_and_opt_in(self):
        s=(ROOT/'App/BMSOverlay.swift').read_text()
        ui=(ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertIn('enabled && independentRegion',s)
        self.assertIn('guard interactive, !imageView.isHidden',s)
        self.assertIn('setReservedInteraction(false)',s.split('func restorePlacement()',1)[1])
        self.assertIn('detailText = nil; expanded = false',s)
        self.assertIn('} ?? text',s)
        self.assertIn('onImage?(cachedImage, configuration)',s)
        self.assertNotIn('onImage?',s.split('private func refreshLocalImage()',1)[1].split('private var cachedText',1)[0])
        self.assertIn('format.opaque = false',s)
        reserved = ui.split('} else if let reserved {',1)[1].split('} else {',1)[0]
        self.assertIn('liveBMSWantsInteraction = true',reserved)
        self.assertIn('refreshLiveBMSInteraction()',reserved)
        self.assertIn('antBMS.setReservedCardInteraction(liveBMSWantsInteraction && stable)',ui)
        self.assertIn('antBMS.setReservedCardInteraction(false)',ui)
