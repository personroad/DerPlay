"""Ensure the checked-in public Xcode project matches a fresh CI generation.
Fresh generation deliberately uses public unsigned signing settings; this is
not an Apple SDK build and does not inspect local developers' signing choices.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class ProjectConsistencyTests(unittest.TestCase):
    def test_public_project_matches_fresh_generation(self):
        with tempfile.TemporaryDirectory(prefix='derplay-project-consistency-') as tmp:
            base = Path(tmp)
            for name in ('App', 'Sources', 'DerPlay/Extensions'):
                shutil.copytree(ROOT / name, base / name)
            (base / 'Tools').mkdir()
            shutil.copy2(ROOT / 'Tools/generate_project.py', base / 'Tools/generate_project.py')
            env = dict(os.environ, TDS_BUNDLE_IDENTIFIER='com.derplay.app', TDS_DEVELOPMENT_TEAM='')
            subprocess.run([sys.executable, str(base / 'Tools/generate_project.py')],
                           check=True, env=env, capture_output=True)
            for name in ('project.pbxproj', 'xcshareddata/xcschemes/TDSCarKit.xcscheme'):
                rel = Path('TDSCarKit.xcodeproj') / name
                self.assertEqual((ROOT / rel).read_bytes(), (base / rel).read_bytes(),
                                 f'Stale checked-in project: {rel}; regenerate with public signing settings')


if __name__ == '__main__':
    unittest.main(verbosity=2)
