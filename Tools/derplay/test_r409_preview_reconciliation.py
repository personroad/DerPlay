"""Production Swift decision + geometry smoke, and source integration checks (not UIKit runtime)."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
S=(ROOT/'App/ReceiverViewController.swift').read_text()
G=(ROOT/'App/FullscreenSafeAreaGeometry.swift').read_text()
class PreviewReconciliationTests(unittest.TestCase):
    def test_production_decision_and_destination_geometry(self):
        policy=S.split('private enum PreviewReturnReconciliation {',1)[1].split('// R258: UIKit owns full-screen',1)[0]
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)
            (p/'Policy.swift').write_text('enum PreviewReturnReconciliation {'+policy)
            (p/'Geometry.swift').write_text(G.replace('import CoreGraphics','#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            (p/'main.swift').write_text('''import Foundation
var count = 0
for n in 0..<256 {
    func bit(_ i: Int) -> Bool { n & (1 << i) != 0 }
    let home = bit(0), active = bit(1), owned = bit(2), exit = bit(3), detached = bit(4), entry = bit(5), inline = bit(6), rotation = bit(7)
    let action = PreviewReturnReconciliation.decide(homeVisible: home, activeCoordinator: active, ownsFullscreen: owned, exitPending: exit, modalDetached: detached, entryPending: entry, rendererInline: inline, rotationPending: rotation)
    switch action {
    case .finishModal: precondition(home && !active && !entry && owned && exit && detached)
    case .finishRotation: precondition(home && !active && !entry && !owned && !exit && inline && rotation)
    case .refresh: precondition(home && !active && !entry && !owned && !exit && inline && !rotation)
    case .wait: precondition(!home || active || entry || (owned ? (!exit || !detached) : (exit || !inline)))
    }
    count += 1
}
let full = CGRect(x:0,y:0,width:844,height:390)
let small = CGRect(x:0,y:0,width:422,height:195)
let portrait = CGRect(x:0,y:0,width:390,height:844)
let g = FullscreenSafeAreaGeometry.self
func check(_ v: CGRect,_ w: CGRect,_ s: CGRect,_ expected: Bool) { precondition(g.matchesFullWindowDestination(v,window:w,scene:s) == expected); count += 1 }
check(full,full,full,true)
check(small,full,full,false)
check(small,small,full,false)
check(portrait,full,full,false)
check(full,full,portrait,false)
check(.zero,full,full,false)
check(full,.zero,full,false)
check(full,full,.zero,false)
check(CGRect(x:0,y:0,width:843.8,height:390),full,full,true)
check(CGRect(x:0,y:0,width:843,height:390),full,full,false)
print("R409 \\(count) production Swift assertions passed")
''')
            subprocess.run(['swiftc','-swift-version','5',str(p/'Policy.swift'),str(p/'Geometry.swift'),str(p/'main.swift'),'-o',str(p/'smoke')],check=True,timeout=90)
            subprocess.run([str(p/'smoke')],check=True,timeout=30)
    def test_real_home_evidence_and_shared_dismissal(self):
        body=S.split('private func settledPreviewAction()',1)[1].split('private func scheduleSettledPreviewReconciliation()',1)[0]
        for token in ('activationState == .foregroundActive','presentedViewController == nil','topViewController === self','transitionCoordinator != nil','viewIfLoaded?.window == nil','!$0.isBeingDismissed','videoSurface.superview === inlineVideoContainer'):
            self.assertIn(token,body)
        dismiss=S.split('private func dismissNativeFullscreen(',1)[1].split('private func prepareNativeZoomReturn',1)[0]
        self.assertLess(dismiss.index('controller.systemDismissalDidSettle ='),dismiss.index('if systemInitiated {'))
        early=dismiss.split('// An early completion',1)[1].split('controller.systemDismissalDidSettle = nil',1)[0]
        self.assertNotIn('cancelNativeFullscreenDismissal',early)
        self.assertIn('self.scheduleSettledPreviewReconciliation()',early)
        self.assertIn('controller.viewIfLoaded?.window == nil',early)
    def test_touch_restored_only_after_real_layout(self):
        body=S.split('private func refreshInlineInteraction()',1)[1].split('private func updateInlinePreviewShadow()',1)[0]
        self.assertIn('inlineVideoContainer.superview === persistentVideoHost && visiblePicture != nil',body)
        self.assertNotIn('touchOwnershipGestureRecognizer',S)
        self.assertIn('videoSurface.isUserInteractionEnabled = enabled',body)
        self.assertIn('inlineGeometryTransitionID == nil',body)
        self.assertIn('!inlinePortraitRecoveryPending',body)
        reconcile=S.split('private func scheduleSettledPreviewReconciliation()',1)[1].split('private func scheduleInlinePortraitRecoveryFallback',1)[0]
        self.assertIn('self.finishInlineGeometryTransition(id)',reconcile)
        self.assertIn('self.fullscreenController?.systemDismissalDidSettle?(false)',reconcile)
        self.assertIn('case .wait, .finishModal:',reconcile)
    def test_entry_canvas_keeps_real_geometry_guard(self):
        entry=S.split('private func entryFullscreenDestinationReady',1)[1].split('private func fullscreenVideoInsets',1)[0]
        for token in ('fullscreenEntryID != nil','fullscreenExitRotationID == nil','inlineGeometryTransitionID == nil','!controller.geometryTransitioning','container.window','rootOrientationMatches','matchesFullWindowDestination'):
            self.assertIn(token,entry)
        insets=S.split('private func fullscreenVideoInsets',1)[1].split('private func livePaneFrames',1)[0]
        self.assertIn('|| entryFullscreenDestinationReady(in: container)',insets)
        self.assertIn('localFullCanvasRasterMatches',insets)
        self.assertIn('allowsFullCanvasViewport',insets)
