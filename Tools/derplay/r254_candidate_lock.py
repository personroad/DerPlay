"""R254 additive candidate integrity overlay; preserves R253 parent lock verbatim."""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LOCK = json.loads((ROOT / 'DerPlay/R254-candidate-lock.json').read_text())
FILES = frozenset(LOCK['files'])
METHODS = frozenset(LOCK['methods'])


def digest(data):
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
