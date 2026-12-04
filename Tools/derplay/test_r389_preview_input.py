"""R389 source integration checks; not UIKit runtime proof."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
C = (ROOT / 'App/ReceiverViewController.swift').read_text()
S = (ROOT / 'App/H264Surface.swift').read_text()
class PreviewInputTests(unittest.TestCase):
    def test_first_frame_reveals_and_lays_out_before_gate(self):
        body = C.split('if !self.displayedVideo {',1)[1].split('self.clearStartupHint()',1)[0]
        tokens = ['self.displayedVideo = true', 'self.performHomeLayoutMutation(', 'self.refreshDerPlayPanel()', 'self.updateVideoAspect()', 'self.refreshInlineInteraction()']
        positions = [body.index(t) for t in tokens]
        self.assertEqual(positions, sorted(positions))
        transaction = C.split('private func performHomeLayoutMutation(', 1)[1].split('private func finishHomeLayoutForSystemTransition()', 1)[0]
        commit = transaction.split('let applyLayout =', 1)[1].split('if let animator =', 1)[0]
        self.assertLess(commit.index('mutation()'), commit.index('self.view.layoutIfNeeded()'))
        self.assertLess(commit.index('self.view.layoutIfNeeded()'), commit.index('self.layoutPersistentVideoCard()'))
        completion = transaction.split('animator.addCompletion', 1)[1]
        self.assertLess(completion.index('self.layoutPersistentVideoCard()'), completion.index('self.refreshInlineInteraction()'))
        self.assertIn('homePreviewAnimationID == nil', C.split('private func refreshInlineInteraction()', 1)[1].split('private func updateInlinePreviewShadow()', 1)[0])
    def test_touch_delivery_does_not_wait_for_scroll_or_ownership(self):
        self.assertIn('scroll.delaysContentTouches = false', C)
        self.assertIn('homeVisualContainer.addSubview(scroll); scroll.addSubview(stack)',C)
        self.assertIn('homeVisualContainer.addSubview(persistentVideoHost)',C)
        self.assertIn('persistentVideoHost.addSubview(inlineVideoContainer)',C)
        self.assertNotIn('touchOwnershipGestureRecognizer',C+S)
        self.assertNotIn('scroll.panGestureRecognizer.require(toFail:',C)
        for token in ('isMultipleTouchEnabled = true','override func touchesBegan','override func touchesMoved','override func touchesEnded','override func touchesCancelled'):
            self.assertIn(token,S)
    def test_gate_keeps_safety_and_deduplicates_reports(self):
        body = C.split('private func refreshInlineInteraction() {',1)[1].split('private func updateInlinePreviewShadow()',1)[0]
        for token in ('running && displayedVideo','inlineGeometryTransitionID == nil','!inlinePortraitRecoveryPending','fullscreenEntryID == nil','fullscreenExitRotationID == nil','!inlineVideoShadow.isHidden','inlineVideoContainer.window != nil','videoSurface.bounds.width > 0','videoSurface.releaseAllTouches()','report != lastInlineTouchGateReport'):
            self.assertIn(token,body)
    def test_touch_diagnostics_preserve_hid_and_avoid_coordinates(self):
        body = S.split('override func touchesBegan',1)[1].split('override func touchesMoved',1)[0]
        self.assertIn('normalized(touch) != nil',body)
        self.assertIn('if accepted { publish() }',body)
        self.assertIn('report != lastTouchBeginReport',body)
        report = body.split('let report =',1)[1].split('\n',1)[0]
        self.assertNotIn('location(',report)
        self.assertNotIn('finger.id',report)
if __name__ == '__main__': unittest.main()
