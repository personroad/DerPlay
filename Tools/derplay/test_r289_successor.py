"""Exact successor and source integration tests; not a UIKit runtime test."""
import hashlib, shutil, tempfile, unittest
from pathlib import Path
from test_glass_ui import CONTROLLER, method

class SuccessorTests(unittest.TestCase):
    def test_exact_successor_and_negative_files(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_transition_reconciles_row_card_and_touch_after_layout(self):
        rotation=method(CONTROLLER,'viewWillTransition')
        self.assertLess(rotation.index('self.updateVideoAspect()'), rotation.index('self.view.layoutIfNeeded()'))
        aspect=method(CONTROLLER,'updateVideoAspect')
        self.assertIn('homeDashboardCanAnimateContent',aspect)
        gate=CONTROLLER.split('private var homeDashboardCanAnimateContent: Bool {',1)[1].split('private func performHomeLayoutMutation',1)[0]
        self.assertIn('&& inlineGeometryTransitionID == nil',gate)
        self.assertIn('&& fullscreenExitRotationID == nil',gate)
        self.assertIn('!UIAccessibility.isReduceMotionEnabled',gate)
        completion=method(CONTROLLER,'finishInlineGeometryTransition')
        for a,b in zip(('updateVideoAspect()', 'view.layoutIfNeeded()', 'updateInlinePreviewShadow()', 'inlineGeometryTransitionID = nil'), ('view.layoutIfNeeded()', 'updateInlinePreviewShadow()', 'inlineGeometryTransitionID = nil', 'refreshInlineInteraction()')):
            self.assertLess(completion.index(a), completion.index(b))
        dismiss=method(CONTROLLER,'dismissNativeFullscreen')
        for a,b in zip(('self.restoreInlineVideoSurface()', 'self.updateVideoAspect()', 'self.view.layoutIfNeeded()', 'self.updateInlinePreviewShadow()', 'self.fullscreenExitRotationID = nil'), ('self.updateVideoAspect()', 'self.view.layoutIfNeeded()', 'self.updateInlinePreviewShadow()', 'self.fullscreenExitRotationID = nil', 'self.refreshInlineInteraction()')):
            self.assertLess(dismiss.index(a),dismiss.index(b))
        self.assertIn('&& fullscreenExitRotationID == nil',method(CONTROLLER,'refreshInlineInteraction'))

if __name__=='__main__': unittest.main(verbosity=2)
