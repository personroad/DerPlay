"""R255 lineage, runtime boundary, and removed-history verification."""
import json
import unittest
from pathlib import Path

import candidate_lock

guard = candidate_lock.for_revision('R255')

ROOT = Path(__file__).resolve().parents[2]


class R255CandidateLockTests(unittest.TestCase):
    def test_current_inventory_replaces_r254_parent_lock(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)
        self.assertTrue((ROOT / 'DerPlay/R254-candidate-lock.json').is_file())

    def test_changed_files_match_r255_lock(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_no_app_runtime_files_changed(self):
        from candidate_lock import check_file
        check_file(self, 'App/ReceiverViewController.swift')

    def test_removed_historical_sources_are_absent(self):
        for relative in guard.LOCK["removed_historical_source_files"]:
            with self.subTest(path=relative):
                self.assertFalse((ROOT / relative).exists())

    def test_version_and_build_are_unchanged(self):
        self.assertEqual(guard.LOCK["formal_version"], "0.0.1")
        self.assertEqual(guard.LOCK["build"], "18")


if __name__ == "__main__":
    unittest.main(verbosity=2)
