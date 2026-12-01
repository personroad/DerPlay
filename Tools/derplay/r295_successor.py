"""R295 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = "0d67856e935654627a74e864d93abf2b8c2ff13e93cbd477a2d25471646bd68e"
SCOPE = frozenset(('App/ReceiverViewController.swift', 'Tools/derplay/r294_successor.py', 'Tools/derplay/test_r294_successor.py', 'Tools/derplay/test_r242_history_transition.py', 'Tools/derplay/test_r250_corner_transition.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
