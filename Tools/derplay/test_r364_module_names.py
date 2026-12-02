"""Conservative source guard for top-level nominal names in the generated App target.
Not a Swift parser or a substitute for Apple SDK type checking.
"""
import collections
import re
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
DECL = re.compile(r"^(?:(?:public|internal|private|fileprivate|final|indirect|open|package)\s+)*(?:class|struct|enum|protocol|actor|typealias)\s+([A-Za-z_][A-Za-z0-9_]*)\b", re.M)

def collisions(sources):
    names = collections.defaultdict(list)
    for path, source in sources:
        for match in DECL.finditer(source):
            names[match.group(1)].append(path)
    return {name: paths for name, paths in names.items() if len(paths) > 1}

class AppModuleNamesTests(unittest.TestCase):
    def test_generated_target_nominal_names(self):
        # CI regenerates the project after preflight; the checked-in project can lag.
        generator = (ROOT/'Tools/generate_project.py').read_text()
        extensions = re.findall(r"root / '(DerPlay/Extensions/[^']+\.swift)'", generator)
        self.assertTrue(extensions)
        paths = sorted(set(ROOT.glob('App/*.swift')) | set(ROOT.glob('Sources/TDSCarKitCore/**/*.swift')) | {ROOT/p for p in extensions})
        self.assertTrue(paths)
        self.assertEqual(collisions((str(p.relative_to(ROOT)), p.read_text()) for p in paths), {})

    def test_duplicate_detected(self):
        self.assertEqual(collisions([('A.swift', 'final class Example {}'), ('B.swift', 'struct Example {}')]), {'Example': ['A.swift', 'B.swift']})

    def test_transport_and_metadata_separation(self):
        self.assertIn('final class CarPlayMediaSession {', (ROOT/'App/CarPlayMediaSession.swift').read_text())
        self.assertIn('struct CarPlayMediaMetadataSession {', (ROOT/'App/CarPlayMediaMetadata.swift').read_text())
        for name in ('CarPlayMediaMetadata', 'CarPlayMusicCard', 'CarPlayContentCoordinator'):
            source = (ROOT/f'App/{name}.swift').read_text()
            self.assertNotRegex(source, r'\bCarPlayMediaSession\b')
            self.assertIn('CarPlayMediaMetadataSession', source)
