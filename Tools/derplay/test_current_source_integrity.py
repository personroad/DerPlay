import tempfile
import unittest
from pathlib import Path
from current_source_integrity import DIRECTORIES, inventory, verify

class CurrentSourceIntegrityTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        for name in DIRECTORIES:
            (self.root / name).mkdir(parents=True)
        (self.root / 'Package.swift').write_text('package')
        self.source = self.root / 'App/A.swift'
        self.source.write_text('original')
        self.expected = inventory(self.root)

    def test_unchanged(self):
        self.assertEqual(verify(self.root, self.expected), [])

    def test_edit_detected(self):
        self.source.write_text('changed')
        self.assertEqual(verify(self.root, self.expected), ['App/A.swift'])

    def test_missing_detected(self):
        self.source.unlink()
        self.assertEqual(verify(self.root, self.expected), ['App/A.swift'])

    def test_new_source_detected_then_explicitly_recorded(self):
        (self.root / 'App/B.swift').write_text('new')
        self.assertEqual(verify(self.root, self.expected), ['App/B.swift'])
        self.assertEqual(verify(self.root, inventory(self.root)), [])

    def test_symlink_rejected(self):
        (self.root / 'App/link').symlink_to(self.source)
        with self.assertRaises(ValueError):
            inventory(self.root)

    def test_missing_directory_rejected(self):
        (self.root / 'Tests').rmdir()
        with self.assertRaises(ValueError):
            inventory(self.root)
