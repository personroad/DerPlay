"""Current-source behavioral protection; does not pin implementation bytes."""
import hashlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

class RegionDefinitionTests(unittest.TestCase):
    def smoke(self, name, files):
        with tempfile.TemporaryDirectory(prefix='derplay-region-') as tmp:
            exe = Path(tmp) / 'smoke'
            subprocess.run(['swiftc', *(str(ROOT / n) for n in files), str(ROOT / 'Tools/derplay' / name), '-o', str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertRegex(result.stdout, r'(?m)^([1-9][0-9]*)/\1 PASS$')
            print(result.stdout.splitlines()[-1])

    def test_regions_behavior(self):
        self.smoke('ModeRegionGeometrySmoke.swift', ['App/ModeRegionGeometry.swift'])

    def test_mode_definition_persistence_and_isolation(self):
        self.smoke('ModeRegionDefinitionSmoke.swift', ['App/ModeRegionGeometry.swift', 'App/DerPlayProtocolPreferences.swift'])

    def test_actual_project_generator_includes_region_model(self):
        # The existing CI regenerates the project; test actual generation rather
        # than modifying a historical project inventory to pass a string check.
        with tempfile.TemporaryDirectory(prefix='derplay-generated-project-') as tmp:
            base = Path(tmp)
            for directory in ('App', 'Sources', 'DerPlay/Extensions'):
                shutil.copytree(ROOT / directory, base / directory)
            (base / 'Tools').mkdir()
            shutil.copyfile(ROOT / 'Tools/generate_project.py', base / 'Tools/generate_project.py')
            subprocess.run([sys.executable, str(base / 'Tools/generate_project.py')], check=True, capture_output=True)
            project = (base / 'TDSCarKit.xcodeproj/project.pbxproj').read_text()
            name = 'App/ModeRegionGeometry.swift'
            ref = hashlib.sha1(('ref:' + name).encode()).hexdigest()[:24].upper()
            build = hashlib.sha1(('build:' + name).encode()).hexdigest()[:24].upper()
            self.assertIn(f'{ref} = {{ isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "{name}";', project)
            self.assertIn(f'{build} = {{ isa = PBXBuildFile; fileRef = {ref};', project)
            sources = re.search(r'isa = PBXSourcesBuildPhase;[^\n]*?files = \(([^)]*)\)', project)
            self.assertIsNotNone(sources)
            self.assertEqual(sources.group(1).split(',').count(build), 1)
            workflow = (ROOT / '.github/workflows/build-ipa.yml').read_text()
            self.assertIn('python3 Tools/generate_project.py', workflow)
