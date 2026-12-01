"""R321 exact successor; reverses only this round before older lineage checks."""
import hashlib
import json
import subprocess
import tempfile
from pathlib import Path
from current_source_integrity import verify_bytes

ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = "485282422226718bb0e1bd1583c47c3bf7e51f0214620790ef3eacfc8d68a5fb"
SCOPE = frozenset(('docs/DERPLAY_MASTER_HANDOVER.md', 'App/ReceiverViewController.swift', 'Tools/derplay/r320_successor.py', 'Tools/derplay/test_r320_successor.py', 'Tools/derplay/test_r320_local_display_profile.py', 'Tools/derplay/test_r241_local_geometry.py'))


def digest(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def require(ok: bool, message: str) -> None:
    if not ok:
        raise AssertionError(message)


def recover_current(name: str, raw: bytes) -> bytes:
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
def recover_r321(name: str, raw: bytes) -> bytes:
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
