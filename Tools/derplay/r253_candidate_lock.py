"""R253 candidate integrity overlay; does not assert Xcode or device acceptance."""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LOCK = json.loads((ROOT / 'DerPlay/R253-candidate-lock.json').read_text())
FILES = frozenset(LOCK['files'])
METHODS = frozenset(LOCK['methods'])


def digest(data):
    return hashlib.sha256(data).hexdigest()


CURRENT_SOURCE_MANIFEST = json.loads((ROOT / 'DerPlay/R337-current-source.json').read_text())
RETIRED_METHODS = frozenset((
    'setFullscreenTransitionGeometry', 'expandFullscreenSurface', 'animateFullscreenEntry',
    'finishFullscreenEntry', 'addFullscreenExitButton', 'refreshFullscreenExitButton',
    'animateFullscreenReturn', 'prepareCoordinatedFullscreenReturn',
    'cancelCoordinatedFullscreenReturn', 'allowsNativeZoomDismissal',
))


def check_current_inventory(test, root=None):
    from current_source_integrity import verify
    root = ROOT if root is None else Path(root)
    test.assertEqual(verify(root, CURRENT_SOURCE_MANIFEST), [])


def check_file(test, name, expected_current_digest=None):
    """Check a file against the current reviewed inventory, never a retired checkpoint."""
    if name not in CURRENT_SOURCE_MANIFEST:
        test.fail('File is outside the current source inventory: ' + name)
    if expected_current_digest is not None:
        test.assertEqual(expected_current_digest, CURRENT_SOURCE_MANIFEST[name], name + ' expected current digest')
    path = ROOT / name
    test.assertTrue(path.is_file(), 'Missing current source: ' + name)
    test.assertEqual(digest(path.read_bytes()), CURRENT_SOURCE_MANIFEST[name], name)


def check_method(test, name, controller, extract):
    """Compare a supplied method extraction with the current checked-in method."""
    import re
    if name in RETIRED_METHODS or (name in LOCK.get('methods', {}) and LOCK['methods'][name]['candidate_sha256'] is None):
        test.assertNotRegex(controller, r'\bfunc\s+' + re.escape(name) + r'\s*\(')
        return
    canonical = (ROOT / 'App/ReceiverViewController.swift').read_text()
    try:
        from current_ui_method import method as canonical_method
        expected = canonical_method(canonical, name)
        actual = extract(controller, name)
    except (ValueError, IndexError, AssertionError) as error:
        test.fail('Unable to extract current method ' + name + ': ' + str(error))
    test.assertTrue(expected.strip(), 'Current method is empty: ' + name)
    test.assertEqual(actual, expected, 'Method differs from current checked-in source: ' + name)
