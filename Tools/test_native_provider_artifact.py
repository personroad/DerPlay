#!/usr/bin/env python3
"""Integrity gate fixtures, not Apple binary/ABI tests. Uses actual Git source identities."""
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from native_provider_artifact import FRAMEWORKS, MANIFEST, ROOT, framework_hashes, record, verify


class ArtifactTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temp.cleanup)
        cls.root = Path(cls.temp.name) / 'source'
        subprocess.run(['git', 'clone', '--quiet', '--shared', '--no-checkout', str(ROOT), str(cls.root)], check=True)
        cls.head = cls.git('rev-parse', 'HEAD')

    @classmethod
    def git(cls, *args):
        return subprocess.check_output(['git', *args], cwd=cls.root, stderr=subprocess.PIPE, text=True).strip()

    def setUp(self):
        self.git('checkout', '--quiet', '--detach', self.head)
        self.tmp = tempfile.TemporaryDirectory(dir=self.temp.name)
        self.addCleanup(self.tmp.cleanup)
        self.evidence = Path(self.tmp.name)
        self.toolchain = self.evidence / 'toolchain.txt'
        self.toolchain.write_text('TEST FIXTURE ONLY - not Apple SDK evidence\n')
        self.pair = self.evidence / 'prebuilt-frameworks'
        for name in FRAMEWORKS:
            folder = self.pair / (name + '.framework')
            module = folder / 'Modules' / (name + '.swiftmodule')
            module.mkdir(parents=True)
            (module / 'test.swiftinterface').write_text('// fixture\n')
            (folder / name).write_bytes(b'NOT MACH-O ' + name.encode())

    def export(self):
        (self.evidence / 'commit.txt').write_text(self.git('rev-parse', 'HEAD') + '\n')
        (self.evidence / 'worktree.txt').write_text('')
        return record(self.root, self.evidence)

    def test_same_provider_and_manifest_immutable(self):
        self.export()
        self.assertFalse(verify(self.root, self.evidence, self.toolchain)['differentProviderBytes'])
        with self.assertRaisesRegex(ValueError, 'different actual provider'):
            verify(self.root, self.evidence, self.toolchain, require_different_provider=True)
        with self.assertRaises(FileExistsError):
            self.export()

    def test_byte_and_toolchain_tampering(self):
        self.export()
        wrong = self.evidence / 'wrong.txt'; wrong.write_text('other SDK')
        with self.assertRaisesRegex(ValueError, 'toolchain/SDK'):
            verify(self.root, self.evidence, wrong)
        (self.pair / (FRAMEWORKS[0] + '.framework') / FRAMEWORKS[0]).write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'framework bytes'):
            verify(self.root, self.evidence, self.toolchain)

    def test_source_identity_tampering(self):
        data = self.export(); data['producerTree'] = '0' * 40
        (self.evidence / MANIFEST).write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, 'committed source identity'):
            verify(self.root, self.evidence, self.toolchain)

    def test_extra_framework_and_symlink_rejected(self):
        (self.pair / 'Extra.framework').mkdir()
        with self.assertRaisesRegex(ValueError, 'exactly the two'):
            framework_hashes(self.pair)
        (self.pair / 'Extra.framework').rmdir()
        (self.pair / (FRAMEWORKS[0] + '.framework') / 'extra').symlink_to(self.toolchain)
        with self.assertRaisesRegex(ValueError, 'symlink'):
            framework_hashes(self.pair)

    def test_dirty_checkout_rejected(self):
        (self.root / 'untracked-artifact-test.txt').write_text('dirty')
        self.addCleanup((self.root / 'untracked-artifact-test.txt').unlink)
        with self.assertRaisesRegex(ValueError, 'clean tracked source'):
            self.export()

    def test_actual_historical_provider_identity(self):
        try:
            older = self.git('rev-parse', '--verify', '1bef236^{commit}')
        except subprocess.CalledProcessError:
            self.skipTest('Build134 source history absent (e.g. shallow checkout)')
        self.git('checkout', '--quiet', '--detach', older)
        exported = self.export()
        self.git('checkout', '--quiet', '--detach', self.head)
        if (self.root / 'Architecture/NativeABIEpoch.json').is_file():
            with self.assertRaisesRegex(ValueError, 'SDK/shared native source contexts differ'):
                verify(self.root, self.evidence, self.toolchain, require_different_provider=True)
        else:
            admitted = verify(self.root, self.evidence, self.toolchain, require_different_provider=True)
            self.assertTrue(admitted['differentProviderBytes'])
            self.assertEqual(admitted['producerCommit'], exported['producerCommit'])
            self.assertEqual(admitted['hostCommit'], self.head)

if __name__ == '__main__':
    unittest.main(verbosity=2)
