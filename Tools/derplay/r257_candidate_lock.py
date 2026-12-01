"""R257 OEM requestUI source-isolation integrity lock."""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LOCK = json.loads((ROOT / 'DerPlay/R257-candidate-lock.json').read_text(encoding='utf-8'))


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def check_file(test, name, expected_current_digest=None):
    from r253_candidate_lock import CURRENT_SOURCE_MANIFEST
    if name not in CURRENT_SOURCE_MANIFEST:
        test.fail('File is outside the current source inventory: ' + name)
    if expected_current_digest is not None:
        test.assertEqual(expected_current_digest, CURRENT_SOURCE_MANIFEST[name], name + ' expected current digest')
    path = ROOT / name
    test.assertTrue(path.is_file(), 'Missing current source: ' + name)
    test.assertEqual(digest(path.read_bytes()), CURRENT_SOURCE_MANIFEST[name], name)


def check_method(test, name, controller, extract):
    from r253_candidate_lock import check_method as check_current_method
    check_current_method(test, name, controller, extract)


# Retired private handover artifacts are not runtime or public build dependencies.
PRIVATE_HANDOVER_PATHS = frozenset((
    'Tools/derplay/create_r257_handover_package.py',
    'Tools/derplay/test_r257_handover_package.py',
    'R257-START-HERE.md', 'docs/R257-development-report.md',
    'docs/R257-task-progress.md', 'docs/R257-MASTER-HANDOVER.md',
    'docs/DERPLAY_TASKS.md', 'docs/DERPLAY_MASTER_HANDOVER.md',
))
