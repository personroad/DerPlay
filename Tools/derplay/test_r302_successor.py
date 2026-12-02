"""Current-source integrity and CarLife touch regression; no historical patch replay."""
import json
import subprocess
import sys
import unittest
from current_source_integrity import ROOT, verify, verify_bytes


class R302Tests(unittest.TestCase):
    def test_current_inventory(self):
        manifest = json.loads((ROOT / "DerPlay/R337-current-source.json").read_text())
        self.assertEqual(verify(ROOT, manifest), [])

    def test_tampered_current_source_rejected(self):
        name = "App/CarLifeOutput.swift"
        original = (ROOT / name).read_bytes()
        with self.assertRaisesRegex(AssertionError, "Current source digest mismatch"):
            verify_bytes(ROOT, name, original + b"\n// tampered test bytes")

    def test_touch_regression(self):
        subprocess.run(
            [sys.executable, str(ROOT / "Tools/derplay/r301_touch_replay.py")],
            check=True,
            capture_output=True,
        )


if __name__ == "__main__":
    unittest.main(verbosity=2)
