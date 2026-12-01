"""R299 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = 'e6eb16af5895c290f7d4c404bc58fe4f3b8fbe0d1fa3fa11da9bdb872b6df1eb'
SCOPE = frozenset(('App/ReceiverViewController.swift', 'Tools/derplay/r253_candidate_lock.py', 'Tools/derplay/r256_candidate_lock.py', 'Tools/derplay/r289_successor.py', 'Tools/derplay/r295_successor.py', 'Tools/derplay/test_glass_ui.py', 'Tools/derplay/test_r238_fullscreen_exit.py', 'Tools/derplay/test_r241_local_geometry.py', 'Tools/derplay/test_r242_history_transition.py', 'Tools/derplay/test_r245_coordinated_exit.py', 'Tools/derplay/test_r250_corner_transition.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
