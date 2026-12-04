"""Execute production geometry/state policy; source checks for unavailable UIKit runtime."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
C=(ROOT/'App/ReceiverViewController.swift').read_text()
G=(ROOT/'App/FullscreenSafeAreaGeometry.swift').read_text()
S=(ROOT/'App/H264Surface.swift').read_text()
def method(name):
    return C.split('private func '+name+'(',1)[1].split('\n    private func ',1)[0]
class PersistentHostTests(unittest.TestCase):
    def test_real_geometry_and_root_reconciliation(self):
        policy=C.split('private enum RootFullscreenReconciliation {',1)[1].split('// MARK: - Preview return reconciliation',1)[0]
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)
            (p/'Policy.swift').write_text('enum RootFullscreenReconciliation {'+policy)
            (p/'Geometry.swift').write_text(G.replace('import CoreGraphics','#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            (p/'main.swift').write_text('''import Foundation
let g = FullscreenSafeAreaGeometry.self
var count = 0
func check(_ result: Bool) { precondition(result); count += 1 }
for n in 0..<32 {
    func bit(_ i: Int) -> Bool { n & (1 << i) != 0 }
    let current = bit(0), card = bit(1), active = bit(2), target = bit(3), fallback = bit(4)
    let action = RootFullscreenReconciliation.decide(current: current, cardAnimating: card,
        activeCoordinator: active, targetMatches: target, allowMismatch: fallback)
    if !current || card || active { check(action == .wait) }
    else if target { check(action == .settle) }
    else if fallback { check(action == .settleFallback) }
    else { check(action == .wait) }
}
for width: CGFloat in [320, 390, 430, 480, 720] {
    for height: CGFloat in [90, 150, 220, 320, 500] {
        for ratio: CGFloat in [0.5, 0.75, 1, 1.333333333, 1.777777777, 2.4] {
            let row = CGRect(x: 16, y: -40, width: width, height: height)
            let frame = g.aspectFitRect(videoSize: CGSize(width: ratio, height: 1), in: row)!
            check(abs(frame.midX - row.midX) < 0.0001 && abs(frame.midY - row.midY) < 0.0001)
            check(frame.width <= row.width + 0.0001 && frame.height <= row.height + 0.0001)
            check(abs(frame.width / frame.height - ratio) < 0.0001)
        }
    }
}
check(g.aspectFitRect(videoSize: .zero, in: CGRect(x:0,y:0,width:100,height:100)) == nil)
check(g.aspectFitRect(videoSize: CGSize(width:1,height:1), in: .zero) == nil)
for size in [CGSize(width:844,height:390),CGSize(width:852,height:393),CGSize(width:932,height:430)] {
    let full = CGRect(origin:.zero,size:size)
    let transposed = CGRect(x:0,y:0,width:size.height,height:size.width)
    let inset = full.insetBy(dx: 10,dy: 20)
    check(g.matchesRotatingFullWindowDestination(full,target:size,window:full,scene:full))
    check(g.matchesRotatingFullWindowDestination(full,target:size,window:transposed,scene:full))
    check(g.matchesRotatingFullWindowDestination(full,target:size,window:full,scene:transposed))
    check(g.matchesRotatingFullWindowDestination(full,target:size,window:transposed,scene:transposed))
    check(!g.matchesRotatingFullWindowDestination(inset,target:size,window:full,scene:full))
    check(!g.matchesRotatingFullWindowDestination(full,target:size,window:inset,scene:full))
    check(!g.matchesRotatingFullWindowDestination(full,target:size,window:full,scene:inset))
    check(!g.matchesRotatingFullWindowDestination(full,target:inset.size,window:full,scene:full))
    check(!g.matchesRotatingFullWindowDestination(transposed,target:size,window:transposed,scene:transposed))
    check(!g.matchesRotatingFullWindowDestination(.zero,target:size,window:full,scene:full))
    check(!g.matchesRotatingFullWindowDestination(full,target:.zero,window:full,scene:full))
    check(!g.matchesRotatingFullWindowDestination(full,target:size,window:.zero,scene:full))
    check(!g.matchesRotatingFullWindowDestination(full,target:size,window:full,scene:.zero))
}
print("R411 \\(count) production Swift assertions passed")
''')
            subprocess.run(['swiftc','-swift-version','5',str(p/'Policy.swift'),str(p/'Geometry.swift'),str(p/'main.swift'),'-o',str(p/'smoke')],check=True,timeout=90)
            subprocess.run([str(p/'smoke')],check=True,timeout=30)
    def test_card_has_one_parent_across_root_transition(self):
        self.assertEqual(C.count('persistentVideoHost.addSubview(inlineVideoContainer)'),1)
        self.assertNotIn('inlineVideoShadow.addSubview(inlineVideoContainer)',C)
        for name in ('mountRootFullscreen','unmountRootFullscreen','animateRootCardWithoutRotation'):
            body=method(name)
            for token in ('addSubview(inlineVideoContainer)','inlineVideoContainer.removeFromSuperview()','H264Surface()'):
                self.assertNotIn(token,body)
        self.assertIn('if videoSurface.superview !== container { container.addSubview(videoSurface) }',method('installFullscreenSurface'))
        self.assertIn('if videoSurface.superview !== inlineVideoContainer',method('restoreInlineVideoSurface'))
    def test_preview_clip_matches_hit_test_and_scroll(self):
        host=C.split('private final class PersistentVideoHost:',1)[1].split('final class ReceiverViewController:',1)[0]
        for token in ('layer.mask = previewMask','layer.mask = nil','viewport.contains(point)','hit !== self','intersection(viewport ?? bounds)'):
            self.assertIn(token,host)
        layout=method('layoutPersistentVideoCard')
        for token in ('scroll.convert(scroll.bounds, to: persistentVideoHost)','intersection(persistentVideoHost.bounds)','inlineVideoShadow.convert(inlineVideoShadow.bounds, to: persistentVideoHost)','rootFullscreenMask == nil && rootCardAnimationID == nil','inlineVideoContainer.bounds =','inlineVideoContainer.center ='):
            self.assertIn(token,layout)
        self.assertIn('scroll.delegate = self',C)
        self.assertNotIn('touchOwnershipGestureRecognizer',C+S)
        self.assertIn('visiblePicture != nil',method('refreshInlineInteraction'))
    def test_transition_geometry_and_chrome_share_animation(self):
        body=C.split('override func viewWillTransition(to size:',1)[1].split('override func viewDidAppear',1)[0]
        for token in ('rootRotationDestinationSize = rootFullscreenMask != nil ? size : nil','coordinator.animate(alongsideTransition:','self.layoutPersistentVideoCard()','self.updateFullscreenSurfaceGeometry(force: true)','self.fullscreenContainer?.layoutIfNeeded()'):
            self.assertIn(token,body)
        # R445: commit destination inside the system coordinator, not after it.
        self.assertLess(body.index('self.applyRootFullscreenRotationDestination()'),body.index('self.finishInlineGeometryTransition(id)'))
        self.assertNotIn('self.animateRootCardWithoutRotation(id: transition)',body)
        destination=method('applyRootFullscreenRotationDestination')
        self.assertIn('mountRootFullscreen()',destination)
        self.assertIn('unmountRootFullscreen()',destination)
        self.assertIn('unmountRootFullscreen()',method('settleRootFullscreen'))
        self.assertIn('override var prefersStatusBarHidden: Bool { rootFullscreenMounted }',C)
        self.assertIn('updateRootFullscreenChrome()',method('mountRootFullscreen'))
        self.assertIn('updateRootFullscreenChrome()',method('unmountRootFullscreen'))
        self.assertIn('matchesRotatingFullWindowDestination',method('entryFullscreenDestinationReady'))
        self.assertIn('localFullCanvasRasterMatches',method('fullscreenVideoInsets'))
    def test_root_recovery_never_waits_on_stale_id_alone(self):
        request=method('requestRootFullscreenGeometry')
        self.assertLess(request.index('self?.reconcileRootTransition(id, allowMismatch: true)'),request.index('guard inlineGeometryTransitionID == nil'))
        reconcile=method('reconcileRootTransition')
        for token in ('current: fullscreenEntryID == id || fullscreenExitRotationID == id','cardAnimating: rootCardAnimationID != nil','activeCoordinator: transitionCoordinator != nil || navigationController?.transitionCoordinator != nil','targetMatches: matches','guard action != .wait','finishInlineGeometryTransition(rotation)','settleRootFullscreen(cancelled: action == .settleFallback)'):
            self.assertIn(token,reconcile)
        body=method('scheduleSettledPreviewReconciliation')
        self.assertIn('self.reconcileRootTransition(id, allowMismatch: false)',body)
        self.assertIn('self.rootFullscreenMounted',body)
        self.assertIn('self.transitionCoordinator == nil',body)

    def test_visible_viewport_is_also_enforced_on_active_touches(self):
        layout = method('layoutPersistentVideoCard')
        for token in ('videoSurface.superview === inlineVideoContainer',
                      'persistentVideoHost.visibleRect(of: inlineVideoContainer)',
                      'persistentVideoHost.convert($0, to: inlineVideoContainer)',
                      'videoSurface.setPreviewInteractionViewport(nil)'):
            self.assertIn(token, layout)
        self.assertIn('videoSurface.setPreviewInteractionViewport(nil)', method('installFullscreenSurface'))
        setter = S.split('func setPreviewInteractionViewport(', 1)[1].split('func setPreviewClip(',1)[0]
        self.assertLess(setter.index('guard previewInteractionViewport != rect'),setter.index('releaseAllTouches()'))
        normalized = S.split('private func normalized(',1)[1].split('private func publish(',1)[0]
        self.assertIn('viewport.contains(touch.location(in: parent))',normalized)
        publish = S.split('private func publish(',1)[1].split('func releaseAllTouches(',1)[0]
        self.assertIn('guard points.count == fingers.count else { releaseAllTouches(); return }',publish)
