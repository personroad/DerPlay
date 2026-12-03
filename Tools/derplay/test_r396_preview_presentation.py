"""Source integration checks, not UIKit runtime evidence."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
C = (ROOT/'App/ReceiverViewController.swift').read_text()
B = (ROOT/'App/BMSOverlay.swift').read_text()
A = (ROOT/'App/ANTBMSController.swift').read_text()
S = (ROOT/'App/H264Surface.swift').read_text()
class PreviewPresentationTests(unittest.TestCase):
    def test_suppression_does_not_change_telemetry_or_external_image(self):
        body = B.split('func setPreviewSuppressed(',1)[1].split('func restorePlacement()',1)[0]
        self.assertIn('imageView.alpha = suppressed ? 0 : 1',body)
        self.assertIn('imageView.accessibilityElementsHidden = suppressed',body)
        for token in ('cachedImage =','cachedText =','onImage?','isHidden ='):
            self.assertNotIn(token,body)
        self.assertIn('bmsOverlay.setPreviewSuppressed(suppressed)',A)
    def test_local_preview_suppresses_and_fullscreen_restores(self):
        for name in ('restoreInlineVideoSurface','updateInlineSurfaceGeometry'):
            body = C.split('private func '+name+'()',1)[1].split('\n    private func ',1)[0]
            self.assertIn('antBMS.setPreviewCardSuppressed(usesLocalPhoneGeometry)',body)
        body = C.split('private func installFullscreenSurface(',1)[1].split('private func coordinateNativeZoomEntry',1)[0]
        self.assertIn('antBMS.setPreviewCardSuppressed(false)',body)
    def test_first_touch_after_handoff_is_not_deduplicated(self):
        body=S.split('override func didMoveToSuperview()',1)[1].split('@objc private func decodeFailed',1)[0]
        self.assertLess(body.index('lastTouchBeginReport = nil'),body.index('guard superview != nil'))
    def test_preview_scroll_ownership_stays_in_home_hierarchy(self):
        self.assertIn('inlineVideoContainer.addGestureRecognizer(videoSurface.touchOwnershipGestureRecognizer)',C)
        self.assertIn('videoSurface.touchOwnershipGestureRecognizer.delegate = self',C)
        self.assertNotIn('addGestureRecognizer(touchOwnershipGestureRecognizer)',S)
        self.assertEqual(C.count('addGestureRecognizer(videoSurface.touchOwnershipGestureRecognizer)'),1)
        body=C.split('func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)',1)[1].split('private func refreshInlineInteraction()',1)[0]
        for token in ('fullscreenContainer == nil','videoSurface.superview === inlineVideoContainer','videoSurface.isUserInteractionEnabled','target === videoSurface || target.isDescendant(of: videoSurface)'):
            self.assertIn(token,body)
if __name__=='__main__': unittest.main()
