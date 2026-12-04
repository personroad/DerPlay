import hashlib
import io
import plistlib
import tempfile
import unittest
import zipfile
from pathlib import Path
from verify_delivery import verify, PRIVATE_NAMES, REQUIRED_PRIVATE_FILES


def pack(entries):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, 'w', zipfile.ZIP_DEFLATED) as z:
        for name, data in entries.items():
            z.writestr(name, data)
    return buf.getvalue()


def manifest(entries):
    return ''.join(f'{hashlib.sha256(data).hexdigest()}  {name}\n' for name, data in entries.items()).encode()


def fixture(extra=None, mismatch=False, bad_manifest=False, revision=92, wrong_handover=False, tool_mismatch=False):
    source_root = f'DerPlay-R{revision}'
    source = {f'{source_root}/App/Info.plist': plistlib.dumps({'CFBundleVersion': '17'}), f'{source_root}/App/example.swift': b'original', f'{source_root}/LICENSE': b'license', f'{source_root}/Package.swift': b'package', f'{source_root}/Tools/example.py': b'original tool'}
    private = {'project/'+n.removeprefix(source_root+'/'): v for n,v in source.items()}
    private.update({'project/'+n: b'doc' for n in REQUIRED_PRIVATE_FILES})
    private[f'project/R{revision + int(wrong_handover)}-START-HERE.md'] = b'entry'
    if tool_mismatch:
        private['project/Tools/example.py'] = b'changed tool'
    if mismatch:
        private['project/App/example.swift'] = b'changed'
    source.update(extra or {})
    deploy = {f'DerPlay-0.0.1-build17-R{revision}-source.zip': pack(source), 'deploy.cmd': b'cmd', 'deploy.sh': b'sh', 'README.txt': b'readme'}
    deploy['SHA256.txt'] = manifest(deploy)
    outer = {f'DerPlay-build17-R{revision}-all-in-one.zip': pack(deploy), f'DerPlay-build17-R{revision}-private.zip': pack(private), f'DerPlay-build17-R{revision}-test-logs.zip': pack({'test.log': b'example'})}
    outer[f'SHA256-R{revision}.txt'] = manifest(outer)
    outer['README-交付说明.txt'] = b'readme'
    if bad_manifest:
        outer[f'DerPlay-build17-R{revision}-test-logs.zip'] = pack({'test.log': b'changed'})
    return pack(outer)


class DeliveryVerifierTests(unittest.TestCase):
    def check(self, **kwargs):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d)/'bundle.zip'
            p.write_bytes(fixture(**kwargs))
            return verify(p)

    def test_valid(self):
        self.assertTrue(self.check().startswith('PASS'))

    def test_private_path(self):
        with self.assertRaisesRegex(ValueError, 'private path'):
            self.check(extra={'AI_HANDOVER.md': b'private'})

    def test_cache(self):
        with self.assertRaisesRegex(ValueError, 'private path'):
            self.check(extra={'Tools/__pycache__/a.pyc': b'cache'})

    def test_mismatch(self):
        with self.assertRaisesRegex(ValueError, 'runtime mismatch'):
            self.check(mismatch=True)

    def test_digest(self):
        with self.assertRaisesRegex(ValueError, 'SHA256 mismatch'):
            self.check(bad_manifest=True)

    def test_unsafe_path(self):
        with self.assertRaisesRegex(ValueError, 'unsafe'):
            self.check(extra={'../bad': b'bad'})

    def test_revision_neutral_handover(self):
        self.assertTrue(self.check(revision=370).startswith('PASS'))
        self.assertTrue(self.check(revision=371).startswith('PASS'))

    def test_wrong_revision_handover_rejected(self):
        with self.assertRaisesRegex(ValueError, 'missing private handover document'):
            self.check(wrong_handover=True)

    def test_non_runtime_mismatch(self):
        with self.assertRaisesRegex(ValueError, 'source mismatch'):
            self.check(tool_mismatch=True)

    def test_handover_paths_not_public(self):
        for name in ('AI-HANDOVER.md', 'R92-START-HERE.md', 'docs/REQUIREMENT_REGISTER.json', 'docs/project-knowledge/note.md', 'agents.md'):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'private path'):
                self.check(extra={name: b'private'})
