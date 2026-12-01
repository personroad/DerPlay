"""R303 exact lineage and UIKit entry guard source checks; not device tests."""
import unittest, json
from r303_successor import ROOT, SCOPE, digest, recover_current
from test_glass_ui import method

class R303Tests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_entry_identity_before_handoff_and_abort(self):
        entry = method((ROOT/'App/ReceiverViewController.swift').read_text(), 'coordinateNativeZoomEntry')
        registration, animation = entry.split('coordinator.animate(alongsideTransition:', 1)
        animation, completion = animation.split('}, completion:', 1)
        self.assertIn('coordinator.viewController(forKey: .to) === controller', registration)
        self.assertIn('fullscreenEntryID == id, fullscreenController === controller', registration)
        for block, action in ((animation, 'self.installFullscreenSurface'), (completion, 'self.abortNativeFullscreenEntry')):
            guard = block[:block.index(action)]
            self.assertIn('context.viewController(forKey: .to) === controller', guard)
            self.assertIn('self.fullscreenEntryID == id', guard)
            self.assertIn('self.fullscreenController === controller', guard)
            self.assertIn('else { return }', guard)
        self.assertIn('context.isCancelled', completion)
