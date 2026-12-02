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


if __name__ == "__main__":
    unittest.main(verbosity=2)
