"""R294 exact successor and source-order checks; not device animation tests."""
import unittest
from r294_successor import ROOT, SCOPE, recover_current
from test_glass_ui import method
CONTROLLER = (ROOT/'App/ReceiverViewController.swift').read_text()

class R294Tests(unittest.TestCase):
    def test_exact_successor_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_live_entry_uses_native_zoom_and_single_renderer(self):
        show = method(CONTROLLER, 'showFullscreen')
        entry = method(CONTROLLER, 'coordinateNativeZoomEntry')
        install = method(CONTROLLER, 'installFullscreenSurface')
        self.assertIn('controller.preferredTransition = .zoom(options: options)', show)
        self.assertIn('return self.inlineVideoContainer', show)
        self.assertIn('videoSurface.isUserInteractionEnabled = false', show)
        self.assertIn('coordinator.animate(alongsideTransition:', entry)
        self.assertIn('self.installFullscreenSurface(in: controller.view)', entry)
        self.assertIn('NSLayoutConstraint.activate(fullscreenSurfaceConstraints)', install)
        self.assertNotIn('NativeLiveEntryAnimator', CONTROLLER)
        self.assertNotIn('snapshotView(', show + entry)

    def test_cancel_restores_before_releasing_entry_gate(self):
        abort = method(CONTROLLER, 'abortNativeFullscreenEntry')
        sequence = ['fullscreenContainer = nil', 'restoreInlineVideoSurface()', 'updateVideoAspect()',
                    'view.layoutIfNeeded()', 'fullscreenEntryID = nil', 'refreshInlineInteraction()']
        self.assertEqual([abort.index(x) for x in sequence], sorted(abort.index(x) for x in sequence))
