"""R256 lineage and compile-fix integrity verification."""
import json
import plistlib
import unittest
from pathlib import Path

import candidate_lock

guard = candidate_lock.for_revision('R256')

ROOT = Path(__file__).resolve().parents[2]


class R256CandidateLockTests(unittest.TestCase):
    def test_current_inventory_replaces_r255_parent_lock(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)
        self.assertTrue((ROOT / 'DerPlay/R255-candidate-lock.json').is_file())

    def test_changed_files_match_r256_lock(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_compile_fix_does_not_change_runtime_logic_or_build(self):
        self.assertEqual(guard.LOCK["runtime_source_changes"], [])
        self.assertEqual(guard.LOCK["formal_version"], "0.0.1")
        self.assertEqual(guard.LOCK["build"], "18")
        info = plistlib.loads((ROOT / "App/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleShortVersionString"], guard.LOCK["formal_version"])
        self.assertEqual(info["CFBundleVersion"], guard.LOCK["build"])
        self.assertEqual(
            guard.LOCK["compile_support_changes"],
            [
                "App/FullscreenSafeAreaGeometry.swift: explicit CoreGraphics import",
                "Tools/derplay/FullscreenSafeAreaGeometrySmoke.swift: explicit CoreGraphics import",
            ],
        )


if __name__ == "__main__":
    unittest.main(verbosity=2)
