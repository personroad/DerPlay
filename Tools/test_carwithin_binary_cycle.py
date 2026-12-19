#!/usr/bin/env python3
"""Exercise the swap runner with real independently linked native test libraries.
These are deliberately small ABI fixtures, not CarWithin or Apple acceptance.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from carwithin_binary_cycle import digest, run_cycle


class ManifestTests(unittest.TestCase):
    def test_sdk_alias_and_strict_dependency(self):
        from test_carwithin_binary_revision_cycle import redirect_provider_sdk
        from prepare_carwithin_native_unit import stage, ROOT
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            alias = work / 'checkout alias'
            alias.symlink_to(ROOT, target_is_directory=True)
            stage(work / 'stage', alias)
            text = (work / 'stage/CarWithinNativeUnit/Package.swift').read_text()
            target = work / 'current'
            target.mkdir()
            sdk = '/Modules/DerPlayIntegrationContracts'
            expected = text.replace(str(ROOT.resolve()) + sdk, str(target.resolve()) + sdk)
            self.assertNotEqual(expected, text)
            self.assertEqual(redirect_provider_sdk(text, alias, target), expected)
            for bad in (text + text, text.replace(sdk, sdk + 'Other'), ''):
                with self.assertRaisesRegex(ValueError, 'expected exact path'):
                    redirect_provider_sdk(bad, alias, target)


    def test_reviewed_projection_audio_owner_is_staged_for_both_providers(self):
        from test_carwithin_binary_revision_cycle import (
            DEFAULT_OLDER, REVIEWED_SHARED_SWAPS, ROOT, align_shared_swift,
        )
        path, (older_digest, current_digest) = next(iter(REVIEWED_SHARED_SWAPS.items()))
        owner = Path('DerPlayNativeBoundary/Sources/DerPlayNativeBoundary') / path
        before, after = {path: older_digest}, {path: current_digest}
        with tempfile.TemporaryDirectory() as tmp:
            historical, current = Path(tmp) / 'historical', Path(tmp) / 'current'
            for stage in (historical, current):
                (stage / owner).parent.mkdir(parents=True)
            older_source = subprocess.check_output(['git', 'show', f'{DEFAULT_OLDER}:{path}'], cwd=ROOT)
            current_source = (ROOT / path).read_bytes()
            (historical / owner).write_bytes(older_source)
            (current / owner).write_bytes(current_source)
            with self.assertRaisesRegex(ValueError, 'does not match the reviewed'):
                align_shared_swift(historical, current, before, after, [])
            self.assertEqual((historical / owner).read_bytes(), older_source)
            (current / owner).write_bytes(current_source + b'\n')
            with self.assertRaisesRegex(ValueError, 'source hash mismatch'):
                align_shared_swift(historical, current, before, after, [path])
            (current / owner).write_bytes(current_source)
            self.assertEqual(align_shared_swift(historical, current, before, after, [path]), after)
            self.assertEqual((historical / owner).read_bytes(), current_source)


@unittest.skipUnless(shutil.which('cc'), 'native C compiler required')
class BinaryCycleTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.old = self.root / 'old'; self.old.mkdir()
        self.new = self.root / 'new'; self.new.mkdir()
        self.mac = sys.platform == 'darwin'
        self.name = 'libprovider.dylib' if self.mac else 'libprovider.so'
        self.loader = 'DYLD_LIBRARY_PATH' if self.mac else 'LD_LIBRARY_PATH'
        self.lib(self.old, 1)
        self.lib(self.new, 2)
        host = self.root / 'host.c'
        host.write_text(r'''
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
extern int revision(void);
int main(void) {
  Dl_info info; char actual[PATH_MAX], expected[PATH_MAX];
  const char *path = getenv("DERPLAY_EXPECTED_PROVIDER_LIBRARY");
  if (!path || !dladdr((void *)revision, &info) || !realpath(info.dli_fname, actual) ||
      !realpath(path, expected) || strcmp(actual, expected)) return 3;
  puts("PASS: expected provider image loaded");
  printf("revision=%d\n", revision());
  return revision() < 0 ? 4 : 0;
}
''')
        args = ['cc', str(host), '-L' + str(self.old), '-lprovider', '-o', str(self.old / 'host')]
        if not self.mac: args += ['-ldl']
        subprocess.run(args, check=True)
        (self.old / 'shared').write_bytes(b'unchanged shared dependency fixture')

    def lib(self, folder, value):
        source = self.root / 'provider.c'
        source.write_text(f'int revision(void) {{ return {value}; }}\n')
        args = ['cc', '-dynamiclib', '-Wl,-install_name,@rpath/' + self.name] if self.mac else ['cc', '-shared', '-fPIC', '-Wl,-soname,' + self.name]
        subprocess.run(args + [str(source), '-o', str(folder / self.name)], check=True)

    def cycle(self):
        return run_cycle(self.old, self.new, self.root / 'evidence', executable='host', provider=self.name,
                         shared=('shared',), loader_variable=self.loader)

    def test_real_binary_replacement_and_rollback(self):
        result = self.cycle()
        self.assertTrue(result['passed'])
        for phase, version in [('baseline', 1), ('upgrade', 2), ('rollback', 1)]:
            self.assertIn(f'revision={version}', (self.root / 'evidence' / (phase+'.log')).read_text())
        self.assertEqual(digest(self.old / self.name), digest(self.root / 'evidence/runtime' / self.name))
        self.assertEqual(digest(self.old / 'host'), digest(self.root / 'evidence/runtime/host'))

    def test_failed_candidate_still_rolls_back(self):
        self.lib(self.new, -1)
        with self.assertRaises(RuntimeError): self.cycle()
        self.assertIn('revision=1', (self.root / 'evidence/rollback.log').read_text())
        self.assertEqual(digest(self.old / self.name), digest(self.root / 'evidence/runtime' / self.name))

    def test_identical_binary_is_not_upgrade(self):
        shutil.copyfile(self.old / self.name, self.new / self.name)
        with self.assertRaisesRegex(ValueError, 'identical'): self.cycle()
        self.assertFalse((self.root / 'evidence').exists())

    def test_evidence_not_overwritten(self):
        self.cycle()
        with self.assertRaisesRegex(ValueError, 'fresh'): self.cycle()


if __name__ == '__main__': unittest.main(verbosity=2)
