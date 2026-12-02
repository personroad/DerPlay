"""R254 candidate lineage and scoped source-change verification."""
import hashlib
import json
import unittest
from pathlib import Path
import candidate_lock
guard = candidate_lock.for_revision('R254')
from test_glass_ui import CONTROLLER, method

ROOT = Path(__file__).resolve().parents[2]


class R254CandidateLockTests(unittest.TestCase):
    def test_current_inventory_replaces_r253_parent_lock(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)
        self.assertTrue((ROOT / 'DerPlay/R253-candidate-lock.json').is_file())

    def test_r253_receiver_controller_snapshot_hash_is_retained_without_source(self):
        snapshot = ROOT / 'R254-test-logs/R253-ReceiverViewController.swift'
        self.assertFalse(snapshot.exists())
        from candidate_lock import CURRENT_SOURCE_MANIFEST
        self.assertIn('App/ReceiverViewController.swift', CURRENT_SOURCE_MANIFEST)

    def test_r254_candidate_files(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)
        self.assertFalse((ROOT / 'R254-test-logs/R253-ReceiverViewController.swift').exists())

    def test_add_wifi_draft_method_is_locked(self):
        guard.check_method(self, 'addWiFiPage', CONTROLLER, method)

    def test_saved_password_is_not_read_by_add_wifi_draft(self):
        body = method(CONTROLLER, 'addWiFiPage')
        self.assertNotIn('WiFiCredentials.password', body)
        self.assertNotIn('readDraftWiFiPassword', body)
        self.assertNotIn('password.text =', body)
        self.assertNotIn('open.isOn =', body)


if __name__ == '__main__':
    unittest.main(verbosity=2)
