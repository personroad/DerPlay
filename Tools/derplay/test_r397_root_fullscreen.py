"""R397/R401 source integration: these checks do not execute UIKit or certify animation."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
C = (ROOT / 'App/ReceiverViewController.swift').read_text()
A = (ROOT / 'App/AppDelegate.swift').read_text()
def method(name):
    return C.split('private func '+name+'(', 1)[1].split('\n    private func ',1)[0]
class RootFullscreenTests(unittest.TestCase):
    def test_local_scope_preserves_external_presentation(self):
        body=C.split('private func showFullscreen()',1)[1].split('private func beginRootFullscreen',1)[0]
        self.assertLess(body.index('if usesLocalPhoneGeometry'),body.index('NativeVideoFullscreenController(orientationMask: mask)'))
        self.assertIn('beginRootFullscreen(mask: mask)',body)
        self.assertIn('beginRootFullscreen(mask: mask)\n            return',body)
        self.assertIn('present(controller, animated: true)',body)
    def test_bottom_not_declared_but_measured_validated(self):
        body=C.split('func protocolSafeArea(for current:',1)[1].split('func canvasRatio',1)[0]
        self.assertIn('validMeasuredInsets(insets)',body)
        self.assertIn('let side = max(insets.left, insets.right)',body)
        self.assertIn('height: rasterHeight - y)',body)
        self.assertNotIn('rasterHeight - y - bottom',body)
        self.assertIn('insets.top + insets.bottom < containerHeight',C)
    def test_root_reuses_card_and_renderer(self):
        mount=method('mountRootFullscreen')
        self.assertIn('fullscreenContainer = inlineVideoContainer',mount)
        self.assertIn('homeVisualContainer.bringSubviewToFront(persistentVideoHost)',mount)
        self.assertIn('layoutPersistentVideoCard()',mount)
        self.assertNotIn('addSubview(inlineVideoContainer)',mount)
        self.assertIn('installFullscreenSurface(in: inlineVideoContainer)',mount)
        self.assertNotIn('videoSurface.removeFromSuperview()',mount)
        self.assertIn('if videoSurface.superview !== container { container.addSubview(videoSurface) }',method('installFullscreenSurface'))
        restore=method('unmountRootFullscreen')
        self.assertNotIn('addSubview(inlineVideoContainer)',restore)
        self.assertIn('layoutPersistentVideoCard()',restore)
        self.assertIn('restoreRootPreviewHostOrder()',method('settleRootFullscreen'))
        self.assertIn('restoreInlineVideoSurface(reconcileGeometry: false)',restore)
        self.assertLess(restore.index('restoreInlineVideoSurface(reconcileGeometry: false)'),restore.index('updateVideoAspect()'))
        self.assertNotIn('videoSurface.removeFromSuperview()',restore)
    def test_native_root_geometry_not_modal(self):
        start=method('beginRootFullscreen')
        self.assertIn('rootFullscreenMask = mask',start)
        self.assertIn('requestRootFullscreenGeometry',start)
        request=method('requestRootFullscreenGeometry')
        self.assertIn('scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))',request)
        self.assertNotIn('present(',start+request)
        self.assertIn('childForStatusBarHidden',A)
        self.assertIn('if let mask = rootFullscreenMask { return fullscreenExitRotationID == nil ? mask : .portrait }',C)
    def test_root_input_gated_and_restored(self):
        mount=method('mountRootFullscreen'); restore=method('unmountRootFullscreen')
        self.assertIn('videoSurface.isUserInteractionEnabled = false',method('beginRootFullscreen'))
        self.assertIn('videoSurface.isUserInteractionEnabled = false',restore)
        self.assertIn('videoSurface.isUserInteractionEnabled = enabled',method('refreshInlineInteraction'))
        self.assertNotIn('touchOwnershipGestureRecognizer',C)
        settle=method('settleRootFullscreen')
        self.assertLess(settle.index('unmountRootFullscreen()'),settle.index('fullscreenExitRotationID = nil'))
        self.assertLess(settle.index('rootFullscreenMask = nil'),settle.index('refreshInlineInteraction()'))
        gate=method('refreshFullscreenInteraction')
        for token in ('running && displayedVideo','rootFullscreenMounted','inlineGeometryTransitionID == nil','fullscreenExitRotationID == nil','!fullscreenStopPending'):
            self.assertIn(token,gate)
    def test_root_layout_cannot_overwrite_fullscreen_surface(self):
        self.assertIn('guard !rootFullscreenMounted else { return }',method('updateInlineSurfaceGeometry'))
        self.assertIn('guard !rootFullscreenMounted else { return }',method('updateVideoAspect'))
    def test_timeout_is_generation_bound_and_does_not_enable_during_rotation(self):
        body=method('requestRootFullscreenGeometry')
        self.assertIn('self.fullscreenEntryID == id || self.fullscreenExitRotationID == id',body)
        self.assertIn('self?.reconcileRootTransition(id, allowMismatch: true)',body)
        reconcile=method('reconcileRootTransition')
        self.assertIn('current: fullscreenEntryID == id || fullscreenExitRotationID == id',reconcile)
        self.assertIn('activeCoordinator: transitionCoordinator != nil || navigationController?.transitionCoordinator != nil',reconcile)
        self.assertIn('guard action != .wait else { return }',reconcile)
        self.assertIn('guard let mask = rootFullscreenMask, inlineGeometryTransitionID == nil',method('settleRootFullscreen'))
if __name__ == '__main__': unittest.main()
