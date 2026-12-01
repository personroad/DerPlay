"""R293 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = "4ec3c02a6031e741b00ff7799e4bbf2498e413d2b0c1fd4437648bb6c2173ab1"
SCOPE = frozenset(('App/ReceiverViewController.swift', 'Tools/derplay/r289_successor.py', 'Tools/derplay/r291_successor.py', 'Tools/derplay/test_r242_history_transition.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
