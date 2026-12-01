"""R320 exact, reversible source successor tests."""
import json
import unittest
from pathlib import Path

from r320_successor import ROOT, SCOPE, digest, recover_r320 as recover_current


class R320SuccessorTests(unittest.TestCase):
    def test_manifest_and_reversible_parent(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_early_capture_and_verified_landscape_only(self):
        controller = (ROOT / "App/ReceiverViewController.swift").read_text()
        self.assertIn("prepareLocalDisplayGeometry(for: scene)", controller)
        self.assertIn("R320 local display profile captured before CarPlay", controller)
        capture = controller.split("private func captureLocalDisplayEvidence()", 1)[1].split("private func localPhoneAutoRatio()", 1)[0]
        self.assertIn("fullscreenEntryID == nil", capture)
        self.assertIn("scene.interfaceOrientation.isLandscape", capture)
        self.assertIn("evidence.preservingVerifiedInsets(from: previous)", capture)


if __name__ == "__main__":
    unittest.main(verbosity=2)
