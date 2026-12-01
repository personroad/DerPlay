"""Compatibility facade for old R289 audit callers.

Historical reverse/replay patch chains are retired. These helpers now inspect the
current reviewed source inventory and never reconstruct or overwrite an old tree.
"""
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SUCCESSOR_SCOPE = frozenset((
    'App/ReceiverViewController.swift',
    'Tools/derplay/test_frozen_baseline.py',
    'Tools/derplay/test_r254_candidate_lock.py',
    'Tools/derplay/test_r255_candidate_lock.py',
    'Tools/derplay/test_r285_recovery_inventory.py',
    'Tools/derplay/test_r286_source_lineage.py',
))
LEGACY_RUNTIME = frozenset(('App/BMSOverlay.swift', 'App/CarPlayInfo.swift', 'App/ReceiverConfiguration.swift'))
LEGACY_SCOPE = LEGACY_RUNTIME | {'Tools/derplay/test_r253_fullscreen_geometry.py', 'App/ReceiverViewController.swift'}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def recover_parent(base=ROOT):
    """Deprecated compatibility API: return current files without historical replay."""
    base = Path(base)
    return {name: (base / name).read_bytes() for name in SUCCESSOR_SCOPE if (base / name).is_file()}


def parent_bytes(name):
    return (ROOT / name).read_bytes()


def verify_parent_file(test, name, expected):
    from r253_candidate_lock import check_file
    check_file(test, name, expected)


def verify_parent_inventory(test, expected):
    from r253_candidate_lock import check_file
    for name, current_digest in expected.items():
        check_file(test, name, current_digest)


def verify_historical_file(test, name, expected):
    """Deprecated alias: expected is a current-manifest digest, not a historic one."""
    verify_parent_file(test, name, expected)
