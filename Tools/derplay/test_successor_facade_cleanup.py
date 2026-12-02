"""R366 guard: legacy successor facades are retired, behavioral tests remain."""
import ast
import re
import unittest
from pathlib import Path
from current_source_integrity import ROOT


class SuccessorFacadeCleanupTests(unittest.TestCase):
    def test_no_per_round_successor_facades_remain(self):
        tools = ROOT / "Tools/derplay"
        facades = sorted(p.name for p in tools.glob("r*_successor.py"))
        self.assertEqual(facades, [])

    def test_version_specific_candidate_lock_wrappers_are_consolidated(self):
        tools = ROOT / "Tools/derplay"
        wrappers = sorted(p.name for p in tools.glob("r*_candidate_lock.py"))
        self.assertEqual(wrappers, [])

    def test_active_python_sources_do_not_import_retired_facades(self):
        tools = ROOT / "Tools/derplay"
        pattern = re.compile(r"r\d+_successor$")
        offenders = []
        for path in tools.glob("*.py"):
            try:
                tree = ast.parse(path.read_text())
            except SyntaxError as error:
                self.fail(f"Cannot parse {path.name}: {error}")
            for node in ast.walk(tree):
                if isinstance(node, ast.ImportFrom) and node.module and pattern.fullmatch(node.module):
                    offenders.append(f"{path.name}:{node.lineno}:{node.module}")
                elif isinstance(node, ast.Import):
                    for alias in node.names:
                        if pattern.fullmatch(alias.name):
                            offenders.append(f"{path.name}:{node.lineno}:{alias.name}")
        self.assertEqual(offenders, [])

    def test_round_behavior_test_modules_are_retained(self):
        tools = ROOT / "Tools/derplay"
        modules = sorted(p.name for p in tools.glob("test_r*_successor.py"))
        self.assertEqual(len(modules), 26)
        self.assertIn("test_r306_successor.py", modules)
        self.assertIn("test_r312_successor.py", modules)
        self.assertIn("test_r322_successor.py", modules)

    def test_candidate_lock_namespaces_are_revision_isolated(self):
        import candidate_lock
        r253 = candidate_lock.for_revision("R253")
        r257 = candidate_lock.for_revision("R257")
        self.assertIsNot(r253.LOCK, r257.LOCK)
        self.assertEqual(r253.revision, "R253")
        self.assertEqual(r257.revision, "R257")
        self.assertIsNot(r253, r257)

    def test_retired_unreferenced_candidate_locks_stay_archived(self):
        for revision in (200, 201, 202, 203, 204, 205, 206, 251):
            with self.subTest(revision=revision):
                self.assertFalse((ROOT / "DerPlay" / f"R{revision}-candidate-lock.json").exists())

    def test_unsupported_candidate_lock_revision_is_rejected(self):
        import candidate_lock
        with self.assertRaisesRegex(ValueError, "Unsupported candidate-lock revision"):
            candidate_lock.for_revision("R999")


if __name__ == "__main__":
    unittest.main(verbosity=2)
