"""R439 native Zoom route guards; static checks do not execute UIKit."""
import unittest
from pathlib import Path
C=(Path(__file__).resolve().parents[2]/'App/ReceiverViewController.swift').read_text()
def method(name):
    return C.split('private func '+name+'(',1)[1].split('\n    private func ',1)[0]
class LocalNativeZoomTests(unittest.TestCase):
    def test_same_orientation_and_stable_source(self):
        body=method('canUseSettledLocalNativeZoom')
        for token in ('#available(iOS 18.0','scene.activationState == .foregroundActive','rootOrientationMatches(mask, scene: scene)','rootViewportMatches(mask)','navigationController?.transitionCoordinator == nil','homePreviewAnimationID == nil','!homeLayoutTransactionActive','inlineVideoContainer.window === view.window','!inlineVideoContainer.isHidden','visible.contains(source)'):
            self.assertIn(token,body)
    def test_root_fallback_precedes_modal_and_native_zoom_is_real(self):
        body=method('showFullscreen')
        self.assertIn('(usesLocalPhoneGeometry && !canUseSettledLocalNativeZoom(mask: mask))',body)
        self.assertLess(body.index('beginRootFullscreen(mask: mask)'),body.index('NativeVideoFullscreenController(orientationMask: mask)'))
        self.assertIn('controller.preferredTransition = .zoom(options: options)',body)
        self.assertIn('options.interactiveDismissShouldBegin = { _ in false }',body)
        self.assertNotIn('beginLocalZoomOrientation(entryID',body)
    def test_single_renderer_and_return_gate_retained(self):
        self.assertIn('self.installFullscreenSurface(in: controller.view)',method('coordinateNativeZoomEntry'))
        self.assertIn('restoreInlineVideoSurface()',method('prepareNativeZoomReturn'))
        self.assertIn('fullscreenExitRotationID == nil',method('refreshInlineInteraction'))
        self.assertNotIn('H264Surface()',method('showFullscreen'))
