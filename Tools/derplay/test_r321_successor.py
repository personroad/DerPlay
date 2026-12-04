"""Independent screen geometry and live UIKit evidence protection."""
from current_source_integrity import ROOT
import json, subprocess, tempfile, unittest
from pathlib import Path
from test_r320_local_display_profile import method

class R321Tests(unittest.TestCase):
    def test_exact_replay(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_current_geometry_wiring(self):
        src=(ROOT/'App/ReceiverViewController.swift').read_text()
        capture=method(src,'captureLocalDisplayEvidence')
        # R444: exempt only the exact, standalone R442 diagnostic log.
        # All other uses of running (including control flow) remain forbidden.
        diagnostic = r'log("R442 measured orientation=\(scene.interfaceOrientation.rawValue) containerTLBR=\(container.safeAreaInsets) windowTLBR=\(window.safeAreaInsets) activeSession=\(running); measurement applies to next session")'
        lines = capture.splitlines()
        self.assertEqual(sum(line.strip() == diagnostic for line in lines), 1)
        decision_source = '\n'.join(line for line in lines if line.strip() != diagnostic)
        self.assertNotIn('running', decision_source)
        for term in ('displayedVideo','requestGeometryUpdate','restartCarPlay','asyncAfter'):
            self.assertNotIn(term,capture)
        for term in ('scene.interfaceOrientation.isLandscape','container.bounds.size == window.bounds.size','scene.activationState == .foregroundActive','controller.transitionCoordinator == nil','fullscreenEntryID == nil','fullscreenExitRotationID == nil','scene.statusBarManager?.isStatusBarHidden == true'):
            self.assertIn(term,capture)
        native=src.split('private final class NativeVideoFullscreenController:',1)[1]
        self.assertIn('layoutChanged?()',method(native,'viewSafeAreaInsetsDidChange'))
        self.assertIn('self?.captureLocalDisplayEvidence()',src.split('func showFullscreen(',1)[1].split('private func installFullscreenSurface(',1)[0])
        auto=method(src,'localPhoneAutoRatio')
        self.assertIn('return signature.landscapeCanvasRatio', auto)
        self.assertNotIn('protocolSafeArea(', auto)
        self.assertIn('prepareLocalDisplayGeometry(for: scene)',method(src,'viewDidLayoutSubviews'))

    def test_actual_swift_signature_only(self):
        src=(ROOT/'App/ReceiverViewController.swift').read_text()
        evidence=src[src.index('struct LocalPhoneGeometryEvidence: Codable, Equatable {'):]
        info=(ROOT/'App/CarPlayInfo.swift').read_text()
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)
            (p/'Geometry.swift').write_text('import Foundation\n'+evidence+'\n'+info[info.index('struct LocalProtocolSafeArea: Equatable {'):])
            (p/'main.swift').write_text('''import Foundation
 typealias S = LocalPhoneGeometryEvidence.ScreenSignature
 func sig(_ w: Double, _ h: Double, _ scale: Double = 3) -> S {
   .init(logicalShortSide: w, logicalLongSide: h, nativeShortSide: w*3, nativeLongSide: h*3, scale: scale, nativeScale: 3, systemVersion: "test")
 }
 let s = sig(402,874)
 precondition(s.landscapeCanvasRatio?.width == 437 && s.landscapeCanvasRatio?.height == 201)
 for (w,h) in [(375.0,812.0),(390,844),(393,852),(430,932),(320,568),(414,896)] {
   let r = sig(w,h).landscapeCanvasRatio!
   precondition(abs(Double(r.width)/Double(r.height)-h/w) < 0.001)
 }
 for invalid in [sig(0,874),sig(874,402),sig(402,402),sig(.nan,874),sig(402,.infinity),sig(402,874,0),sig(402,874,.nan)] {
   precondition(invalid.landscapeCanvasRatio == nil)
 }
 let noInsets = LocalPhoneGeometryEvidence(signature: s, width: 780, height: 360, containerWidth: 874, containerHeight: 402)
 precondition(noInsets.protocolSafeArea(for: s, rasterWidth: 1748, rasterHeight: 804) == nil)
 precondition(s.landscapeCanvasRatio != nil)
 print("R321 16 signature/safety cases PASS")
 ''')
            subprocess.run(['swiftc',str(p/'Geometry.swift'),str(p/'main.swift'),'-o',str(p/'test')],check=True)
            subprocess.run([str(p/'test')],check=True)
