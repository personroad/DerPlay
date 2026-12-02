"""R257 parent lineage and runtime-change integrity."""
import plistlib
import unittest
from pathlib import Path

import candidate_lock

guard = candidate_lock.for_revision('R257')

ROOT = Path(__file__).resolve().parents[2]


class R257CandidateLockTests(unittest.TestCase):
    def test_current_source_inventory_replaces_parent_lock(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)
        self.assertTrue((ROOT / "DerPlay/R256-candidate-lock.json").is_file())

    def test_changed_files_match_lock(self):
        from candidate_lock import CURRENT_SOURCE_MANIFEST
        for name in sorted(set(guard.LOCK["files"]) - guard.PRIVATE_HANDOVER_PATHS):
            with self.subTest(name=name):
                path = ROOT / name
                self.assertTrue(path.is_file())
                if name in CURRENT_SOURCE_MANIFEST:
                    guard.check_file(self, name)

    def test_formal_version_and_build_remain_unchanged(self):
        info = plistlib.loads((ROOT / "App/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleShortVersionString"], "0.0.1")
        self.assertEqual(info["CFBundleVersion"], "18")
        self.assertEqual(guard.LOCK["formal_version"], "0.0.1")
        self.assertEqual(guard.LOCK["build"], "18")


if __name__ == "__main__":
    unittest.main(verbosity=2)
