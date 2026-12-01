"""Source ordering and exact lineage checks; not UIKit runtime tests."""
import unittest
from r291_successor import ROOT, SCOPE, recover_file
from test_glass_ui import CONTROLLER, method
class R291Tests(unittest.TestCase):
    def test_exact_successor_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_rejected_rotation_layout_before_touch(self):
        body = method(CONTROLLER, "handleInlinePortraitRecoveryError")
        terms = ["inlineGeometryTransitionID = id", "updateVideoAspect()", "view.layoutIfNeeded()", "updateInlinePreviewShadow()", "inlineGeometryTransitionID = nil", "inlinePortraitRecoveryPending = false", "refreshInlineInteraction()"]
        self.assertEqual([body.index(x) for x in terms], sorted(body.index(x) for x in terms))
        self.assertIn("if ownsLayoutGate, inlineGeometryTransitionID == id", body)
        self.assertIn("guard inlinePortraitRecoveryID == id else", body)
