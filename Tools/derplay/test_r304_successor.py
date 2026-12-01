"""R304 exact lineage and dismissal coordinator guard checks (not UIKit runtime)."""
import json
import unittest
from r304_successor import ROOT, SCOPE, digest, recover_current
from test_glass_ui import method

class R304Tests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_dismissal_identity_before_handoff_and_cancel(self):
        dismiss=method((ROOT/'App/ReceiverViewController.swift').read_text(),'dismissNativeFullscreen')
        registration, callbacks=dismiss.split('let registered = controller.transitionCoordinator?.animate(alongsideTransition:',1)
        registration=registration[registration.index('guard controller.transitionCoordinator?.viewController(forKey: .from)'):]
        self.assertIn('fullscreenExitRotationID == exitID, fullscreenController === controller',registration)
        self.assertIn('return',registration)
        animation,completion=callbacks.split('}, completion:',1)
        for block,action in ((animation,'self.prepareNativeZoomReturn'),(completion,'self.cancelNativeFullscreenDismissal')):
            guard=block[:block.index(action)]
            for token in ('context.viewController(forKey: .from) === controller','self.fullscreenExitRotationID == exitID','self.fullscreenController === controller','else { return }'):
                self.assertIn(token,guard)
        self.assertIn('context.isCancelled',completion)
